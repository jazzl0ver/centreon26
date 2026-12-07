# Centreon 2.6 installation on Debian 13 (Trixie) and MariaDB 11.8

Based on the [Amazon Linux 2023 installation](https://github.com/jazzl0ver/centreon26/blob/master/README.md).

Run as root on a freshly booted Debian 13 system (not inside a chroot). This is a fresh installation; do not run the database initialization over an existing Centreon installation. The commands below use Bash. This legacy Centreon version is not officially supported on Debian 13; test before exposing it to production traffic.

Run the installation blocks in order in the same root Bash session. The later blocks use variables defined earlier. Start the session with `set -e -o pipefail` so a failed command or SQL pipeline stops the installation.

```bash
set -e -o pipefail
```

## Install dependencies

```bash
apt-get update
apt-get install -y chrony snmp snmpd snmptrapd \
    nagios4 monitoring-plugins monitoring-plugins-contrib nagios-nrpe-plugin \
    mariadb-server mariadb-client libmariadb-dev libmariadb-dev-compat \
    rrdtool librrds-perl git build-essential pkg-config sudo openssl logrotate \
    apache2 libapache2-mod-php8.4 php8.4-cli php8.4-mysql php8.4-intl \
    php8.4-mbstring php8.4-gd php8.4-ldap php8.4-xml php8.4-zip php-pear \
    curl perl libdbi-perl libdbd-mysql-perl libnet-snmp-perl \
    libconfig-inifiles-perl libmonitoring-plugin-perl libnet-dns-perl \
    libxml-simple-perl libjson-perl libwww-perl libdate-manip-perl bsd-mailx

systemctl enable --now chrony
systemctl stop nagios4
systemctl disable --now snmptrapd.socket
systemctl stop snmptrapd.service
```

## Install Centreon

```bash
CENTREON_HOME=/opt/centreon
mkdir -p "$CENTREON_HOME"
git clone --no-checkout https://github.com/jazzl0ver/centreon26.git "$CENTREON_HOME"
git -C "$CENTREON_HOME" checkout --detach 0fbd96fd4deb51cab1ba67fa0a4514777d5fc9fe

getent group centreon >/dev/null || groupadd -r centreon
getent passwd centreon >/dev/null || useradd -r -g centreon -m \
    -d "$CENTREON_HOME/var/spool/centreon" -s /usr/sbin/nologin centreon

mkdir -p "$CENTREON_HOME/usr/share/centreon/"{filesGeneration/nagiosCFG,filesGeneration/broker,filesUpload,GPL_LIB/SmartyCache}
install -d -o centreon -g centreon "$CENTREON_HOME/var/spool/centreon"
chown -R centreon:centreon "$CENTREON_HOME/var/log/centreon" \
    "$CENTREON_HOME/var/lib/centreon"
chmod -R g+rwX "$CENTREON_HOME/var/lib/centreon" "$CENTREON_HOME/var/log/centreon"
for d in filesGeneration filesUpload GPL_LIB/SmartyCache; do
    chown -R centreon:centreon "$CENTREON_HOME/usr/share/centreon/$d"
    chmod -R g+rwX "$CENTREON_HOME/usr/share/centreon/$d"
    find "$CENTREON_HOME/usr/share/centreon/$d" -type d -exec chmod g+s {} +
done
chmod 2770 "$CENTREON_HOME/usr/share/centreon/filesGeneration"

# Keep the local NDO daemon configuration and credentials managed by systemd.
# A Central poller export can still update Nagios and its NDO module settings.
sed -i '/foreach (glob($nagiosCFGPath .* as $filename) {/a\                    if (basename($filename) === "ndo2db.cfg") { continue; }' \
    "$CENTREON_HOME/usr/share/centreon/www/include/configuration/configGenerate/xml/moveFiles.php"

ln -s "$CENTREON_HOME/usr/share/centreon" /usr/share/centreon
ln -s "$CENTREON_HOME/var/lib/centreon" /var/lib/centreon
ln -s "$CENTREON_HOME/etc/centreon" /etc/centreon
ln -s "$CENTREON_HOME/var/log/centreon" /var/log/centreon
ln -s "$CENTREON_HOME/var/spool/centreon" /var/spool/centreon
ln -s "$CENTREON_HOME/usr/sbin/p1.pl" /usr/sbin/p1.pl
ln -s "$CENTREON_HOME/usr/share/perl5/vendor_perl/centreon" /usr/share/perl5/centreon
ln -s "$CENTREON_HOME/etc/logrotate.d/centreon" /etc/logrotate.d/centreon

# Do not overwrite plugins provided by Debian.
for f in "$CENTREON_HOME"/usr/lib/nagios/plugins/*; do
    [ -e "$f" ] || continue
    dst=/usr/lib/nagios/plugins/${f##*/}
    if [ ! -e "$dst" ] && [ ! -L "$dst" ]; then ln -s "$f" "$dst"; fi
done

ln -s /usr/share/centreon/www/lib/HTML /usr/share/centreon/www/include/configuration/configObject/command/HTML
ln -s /usr/share/centreon/www/lib/HTML /usr/share/centreon/www/include/monitoring/external_cmd/popup/HTML

sed -i 's|^PERFFILE=.*|PERFFILE="/var/lib/centreon/perfdata/service-perfdata"|' \
    "$CENTREON_HOME/usr/lib/nagios/plugins/process-service-perfdata"
chmod g+s "$CENTREON_HOME/var/lib/centreon/perfdata"

usermod -aG centreon,www-data nagios
usermod -aG centreon,nagios www-data
usermod -aG nagios centreon

# Centreon needs to generate the local Nagios configuration.
chgrp -R nagios /etc/nagios4
chmod -R g+rwX /etc/nagios4
find /etc/nagios4 -type d -exec chmod g+s {} +
chmod 2770 /etc/nagios4

chgrp nagios /var/lib/nagios4
chgrp -R www-data /var/lib/nagios4/spool /var/lib/nagios4/rw
chmod -R g+rwX /var/lib/nagios4/spool /var/lib/nagios4/rw
find /var/lib/nagios4/spool /var/lib/nagios4/rw -type d -exec chmod g+s {} +

# /run is tmpfs; recreate the directory on each boot.
cat > /etc/tmpfiles.d/centreon.conf <<'TMPFILES'
d /run/centreon 2775 centreon centreon -
TMPFILES
systemd-tmpfiles --create /etc/tmpfiles.d/centreon.conf
```

## Adapt paths and Apache configuration

```bash
# Read the paths from the installed Nagios package instead of assuming RPM paths.
NAGIOS_CFG=/etc/nagios4/nagios.cfg
nagios_value() { sed -n "s/^$1=//p" "$NAGIOS_CFG" | head -n1; }
NAGIOS_LOG=$(dirname "$(nagios_value log_file)")
NAGIOS_STATUS=$(nagios_value status_file)
NAGIOS_COMMAND=$(nagios_value command_file)
NAGIOS_RETENTION=$(nagios_value state_retention_file)
NAGIOS_LOCK=$(nagios_value lock_file)
NAGIOS_ARCHIVE=$(nagios_value log_archive_path)
NAGIOS_TEMP=$(nagios_value temp_file)
NAGIOS_RESULTS=$(nagios_value check_result_path)
NAGIOS_CACHE=$(nagios_value object_cache_file)
NAGIOS_PRECACHE=$(nagios_value precached_object_file)
printf '%s\n' "$NAGIOS_LOG" "$NAGIOS_STATUS" "$NAGIOS_COMMAND" "$NAGIOS_RETENTION" "$NAGIOS_LOCK" "$NAGIOS_ARCHIVE" "$NAGIOS_TEMP" "$NAGIOS_RESULTS"
for path in "$NAGIOS_LOG" "$NAGIOS_STATUS" "$NAGIOS_COMMAND" "$NAGIOS_RETENTION" \
    "$NAGIOS_LOCK" "$NAGIOS_ARCHIVE" "$NAGIOS_TEMP" "$NAGIOS_RESULTS" \
    "$NAGIOS_CACHE" "$NAGIOS_PRECACHE"; do
    [[ "$path" == /* ]] || { printf 'Expected an absolute Nagios path, got %q\n' "$path" >&2; exit 1; }
done

for f in /etc/centreon/instCent*.conf /usr/share/centreon/www/install/install.conf.php; do
    sed -i -E \
        -e 's#/usr/lib64/nagios#/usr/lib/nagios#g' \
        -e 's#/usr/sbin/nagios([^[:alnum:]_]|$)#/usr/sbin/nagios4\1#g' \
        -e 's#/etc/nagios([^[:alnum:]_]|$)#/etc/nagios4\1#g' \
        -e 's#/sbin/service nagios([^[:alnum:]_]|$)#/sbin/service nagios4\1#g' \
        -e 's#/etc/init.d/nagios([^[:alnum:]_]|$)#/etc/init.d/nagios4\1#g' \
        -e 's#/etc/httpd/conf.d#/etc/apache2/conf-available#g' \
        -e 's#/etc/httpd#/etc/apache2#g' \
        -e "s#/var/log/nagios([^[:alnum:]_]|$)#${NAGIOS_LOG:?}\\1#g" \
        -e 's#\bapache\b#www-data#g' "$f"
done

# Keep the RPM Apache configuration in the repository unchanged.
install -m 0644 "$CENTREON_HOME/etc/httpd/conf.d/10-centreon.conf" \
    /etc/apache2/conf-available/centreon.conf
sed -i 's/Options Indexes/Options -Indexes/' /etc/apache2/conf-available/centreon.conf
# Restrict this legacy web application to localhost until TLS and access control are configured.
sed -i 's/Require all granted/Require local/' /etc/apache2/conf-available/centreon.conf
cat >> /etc/apache2/conf-available/centreon.conf <<'APACHE'
<Directory "/usr/share/centreon/www/install">
    Require all denied
</Directory>
APACHE
a2enconf centreon
# This installation uses the Centreon interface for Nagios.
a2disconf nagios4-cgi
printf 'date.timezone = Etc/UTC\n' > /etc/php/8.4/mods-available/centreon.ini
phpenmod centreon
apache2ctl configtest

# Use only the service commands required by the local poller.
cat > /etc/sudoers.d/centreon <<'SUDOERS'
User_Alias CENTREON = www-data, nagios, centreon
Cmnd_Alias CENTREON_NAGIOS = /sbin/service nagios4 start, /sbin/service nagios4 stop, /sbin/service nagios4 restart, /sbin/service nagios4 reload
Cmnd_Alias CENTREON_NDO = /sbin/service ndo2db start, /sbin/service ndo2db stop, /sbin/service ndo2db restart
CENTREON ALL=(root) NOPASSWD: CENTREON_NAGIOS, CENTREON_NDO
SUDOERS
chmod 0440 /etc/sudoers.d/centreon
visudo -cf /etc/sudoers.d/centreon
```

Debian's Nagios command pipe, status file and retention file may be outside the log directory. The SQL customization below uses the installed package's actual paths. If migrating an existing Centreon database, update those values in the poller and engine configuration in the web UI instead of importing the fresh seed SQL.

## MariaDB and SQL initialization

```bash
# The MySQL-specific validate_password and restrict_fk_on_non_standard_key
# settings from the Amazon Linux README do not apply to MariaDB.
cat > /etc/mysql/mariadb.conf.d/60-centreon.cnf <<'MYSQL'
[mysqld]
sql_mode=NO_ENGINE_SUBSTITUTION
innodb_file_per_table=1
MYSQL
systemctl enable --now mariadb
systemctl restart mariadb
if [ "$(mariadb -u root --batch --skip-column-names -e \
    "SELECT COUNT(*) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME IN ('centreon', 'centreon_storage', 'centreon_status')")" != 0 ]; then
    printf '%s\n' 'Existing Centreon database found. Stop before importing the fresh schema.' >&2
    exit 1
fi

# Hex passwords are safe for sed substitutions and SQL string literals.
dbpasswd=$(openssl rand -hex 24)
adminpasswd=$(openssl rand -hex 16)
install -m 0600 /dev/null /root/centreon-install-passwords
printf 'Database: %s\nWeb admin: %s\n' "$dbpasswd" "$adminpasswd" > /root/centreon-install-passwords

SQLDIR=/usr/share/centreon/www/install
INSTALLDIR=/usr/share/centreon/install
sed -e '/^[[:space:]]*SET GLOBAL validate_password\.policy/d' \
    -e "s/@CENTREON_DB_PASS@/$dbpasswd/g" \
    "$INSTALLDIR/centreon-create-databases.sql" | mariadb -u root

# The web application uses a Unix socket. The NDO poller seed uses TCP on
# 127.0.0.1, so create the corresponding MariaDB account as well.
mariadb -u root <<SQL
CREATE USER 'centreon'@'127.0.0.1' IDENTIFIED BY '$dbpasswd';
GRANT ALL PRIVILEGES ON centreon.* TO 'centreon'@'127.0.0.1';
GRANT ALL PRIVILEGES ON centreon_storage.* TO 'centreon'@'127.0.0.1';
GRANT ALL PRIVILEGES ON centreon_status.* TO 'centreon'@'127.0.0.1';
SQL

# Generate macros from the adapted install.conf.php.
rm -f "$INSTALLDIR/sql_macros.sed"
"$INSTALLDIR/prepare_sql_macros.sh"
sed -i -E \
    -e 's|/usr/lib64/nagios/ndomod.o|/usr/lib/nagios/ndomod.o|g' \
    -e 's|/usr/sbin/nagios:g|/usr/sbin/nagios4:g|' \
    -e 's|/usr/bin/nagiostats|/usr/sbin/nagios4stats|g' \
    -e 's|/sbin/service nagios:g|/sbin/service nagios4:g|' \
    -e '/^s:@ADMIN_PASSWORD@:/d' \
    "$INSTALLDIR/sql_macros.sed"

# Render each SQL file on import so the source tree contains no seeded passwords.
# The storage seed supplies NULL for auto_drop. Use the schema's default.
import_sql() {
    sed -f "$INSTALLDIR/sql_macros.sed" \
        -e "s/@ADMIN_PASSWORD@/$adminpasswd/g" \
        -e "s/@DB_PASS@/$dbpasswd/g" "$SQLDIR/$2" |
    sed \
        -e "s|$NAGIOS_LOG/status.log|$NAGIOS_STATUS|g" \
        -e "s|$NAGIOS_LOG/rw/nagios.cmd|$NAGIOS_COMMAND|g" \
        -e "s|$NAGIOS_LOG/retention.dat|$NAGIOS_RETENTION|g" \
        -e "s|$NAGIOS_LOG/nagios.lock|$NAGIOS_LOCK|g" \
        -e "s|$NAGIOS_LOG/nagios.tmp|$NAGIOS_TEMP|g" \
        -e "s|$NAGIOS_LOG/archives/|${NAGIOS_ARCHIVE%/}/|g" \
        -e "s|'tcp', '/var/run/ndo.sock'|'unix', '/run/ndo/ndo.sock'|" \
        -e "s|'tcpsocket', '127.0.0.1'|'unixsocket', '/run/ndo/ndo.sock'|" \
        -e '/^INSERT INTO `config` VALUES (1,.*nagios\.log/s/,360,2,0,NULL,NULL,NULL,/,360,2,0,DEFAULT,NULL,NULL,/' \
        -e 's|/usr/share/nagios\b|/usr/share/nagios4|g' |
    mariadb -u root "$1"
}

import_sql centreon createTables.sql
import_sql centreon_storage createTablesCentstorage.sql
import_sql centreon_storage installBroker.sql

for f in insertMacros.sql insertCmd-Tps.sql var/baseconf/nagios.sql \
    var/baseconf/ndoutils.sql insertTopology.sql insertBaseConf.sql insertACL.sql; do
    import_sql centreon "$f"
done

mariadb -u root centreon <<SQL
UPDATE nagios_server SET nagios_perfdata='/var/lib/centreon/perfdata/service-perfdata' WHERE id=1;
UPDATE cfg_nagios SET check_result_path='$NAGIOS_RESULTS', use_check_result_path='1',
    object_cache_file='$NAGIOS_CACHE', precached_object_file='$NAGIOS_PRECACHE' WHERE nagios_server_id=1;
INSERT INTO cron_operation (name, system, running, activate) VALUES ('centAcl.php', '1', '0', '1');
SQL

chown root:centreon /etc/centreon/centreon.conf.php /etc/centreon/conf.pm
chmod 0640 /etc/centreon/centreon.conf.php /etc/centreon/conf.pm
sed -i "s/@CENTREON_DB_PASS@/$dbpasswd/g" /etc/centreon/centreon.conf.php /etc/centreon/conf.pm

# The login form detects this directory on disk even if Apache denies it.
mv "$SQLDIR" "$INSTALLDIR/web-installer"
```

Stop if any SQL import fails. Do not ignore MariaDB errors or continue with a partially initialized schema. Verify any remaining install-time placeholders before starting Centreon.

## Build and configure NDOUtils

```bash
cd /usr/local/src
git clone --no-checkout https://github.com/NagiosEnterprises/ndoutils.git
cd ndoutils
git checkout --detach 8ab7c702ae90b75d4238bc87499353a22b23a3dd
# Fix NDOUtils ABI incompatibility with Nagios 4.4.6
# shipped with Debian 13.
# Remove fields absent from Nagios 4.4.6 host/service structures
# to prevent segmentation faults in ndomod_write_object_config().
sed -i -E \
    '/^[[:space:]]*char[[:space:]]*\*event_handler_period;/d;
     /^[[:space:]]*struct timeperiod[[:space:]]*\*event_handler_period_ptr;/d' \
    include/nagios-4x/objects.h
# MariaDB returns NULL for FROM_UNIXTIME(0). Keep the zero-date sentinel
# used by NDO for unset timestamps in NOT NULL columns.
sed -i "s|FROM_UNIXTIME(%lu)|COALESCE(FROM_UNIXTIME(%lu), '0000-00-00 00:00:00')|" src/db.c
./configure --prefix="$CENTREON_HOME" \
    --sysconfdir="$CENTREON_HOME/etc/ndo" \
    --localstatedir=/run/ndo
make all
make install
make install-config

# Initialize the NDO schema from the NDOUtils SQL file, once only.
mariadb -u root centreon_status < db/mysql.sql
mariadb -u root -e 'CREATE TABLE centreon_status.centreon_acl LIKE centreon_storage.centreon_acl;'

ln -s "$CENTREON_HOME/bin/ndomod.o" /usr/lib/nagios/ndomod.o
for f in ndo2db ndomod; do
    install -m 0640 -o root -g nagios "$CENTREON_HOME/etc/ndo/$f.cfg-sample" "/etc/nagios4/$f.cfg"
    ln -s "/etc/nagios4/$f.cfg" "$CENTREON_HOME/etc/ndo/$f.cfg"
done
chown www-data:nagios /etc/nagios4/ndomod.cfg
chmod 0660 /etc/nagios4/ndomod.cfg

sed -i \
    -e 's|^lock_file=.*|lock_file=/run/ndo/ndo2db.pid|' \
    -e 's|^socket_type=.*|socket_type=unix|' \
    -e 's|^db_host=.*|db_host=127.0.0.1|' \
    -e 's|^db_name=.*|db_name=centreon_status|' \
    -e 's|^db_user=.*|db_user=centreon|' \
    -e "s|^db_pass=.*|db_pass=$dbpasswd|" /etc/nagios4/ndo2db.cfg
sed -i \
    -e 's|^instance_name=.*|instance_name=Central|' \
    -e 's|^output_type=.*|output_type=unixsocket|' \
    -e 's|^output=.*|output=/run/ndo/ndo.sock|' /etc/nagios4/ndomod.cfg

cat > /etc/systemd/system/ndo2db.service <<'UNIT'
[Unit]
Description=Nagios NDO2DB
After=network.target mariadb.service
Requires=mariadb.service
Before=nagios4.service

[Service]
Type=simple
User=nagios
Group=nagios
RuntimeDirectory=ndo
ExecStart=/opt/centreon/bin/ndo2db -c /etc/nagios4/ndo2db.cfg -f
Restart=on-failure
[Install]
WantedBy=multi-user.target
UNIT

# The poller configuration is writable by Centreon during exports.
# Run Nagios itself under its dedicated account from the first instruction.
install -d /etc/systemd/system/nagios4.service.d
cat > /etc/systemd/system/nagios4.service.d/centreon.conf <<'UNIT'
[Service]
User=nagios
Group=nagios
RuntimeDirectory=nagios4
PIDFile=
UNIT

# Attach the module to the packaged configuration for the initial test.
grep -q '^broker_module=.*ndomod.o' /etc/nagios4/nagios.cfg || \
    printf '\nbroker_module=/usr/lib/nagios/ndomod.o config_file=/etc/nagios4/ndomod.cfg\n' >> /etc/nagios4/nagios.cfg
sed -i 's/^event_broker_options=.*/event_broker_options=-1/' /etc/nagios4/nagios.cfg

systemctl daemon-reload
systemctl enable --now ndo2db
/usr/sbin/nagios4 -v /etc/nagios4/nagios.cfg
systemctl enable --now nagios4
```

NDOUtils is legacy software. The local Nagios poller sends events through the Unix socket `/run/ndo/ndo.sock`. Distributed pollers require separate configuration.

Do not apply the original oversized SysV IPC sysctl values or `ipcmni_extend` blindly. Check the NDO logs and `ipcs -l` first. If higher limits are needed, size them for the host and verify kernel support.

## Centreon systemd services and timers

The RPM init scripts source `/etc/init.d/functions`, which does not exist on Debian. Use native units instead.

```bash
for svc in centcore centstorage; do
    cat > "/etc/systemd/system/$svc.service" <<UNIT
[Unit]
Description=Centreon $svc
After=network.target mariadb.service ndo2db.service nagios4.service
Requires=mariadb.service

[Service]
Type=simple
User=centreon
Group=centreon
UMask=0002
ExecStart=/usr/share/centreon/bin/$svc --logfile=/var/log/centreon/$svc.log --severity=error --config=/etc/centreon/conf.pm
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
TimeoutStopSec=60

[Install]
WantedBy=multi-user.target
UNIT
done

# Copy the timers and one-shot services, adapting the Apache account.
for f in "$CENTREON_HOME"/etc/systemd/system/*; do
    dst=/etc/systemd/system/${f##*/}
    install -m 0644 "$f" "$dst"
    sed -i -e 's/^User=apache$/User=www-data/' \
        -e 's/^Group=apache$/Group=www-data/' "$dst"
done

# Verify Perl modules before launching daemons.
perl -MDBD::mysql -MConfig::IniFiles -MNet::SNMP -MRRDs -e 'print "Perl dependencies OK\n"'
for svc in centcore centstorage; do
    perl -c "/usr/share/centreon/bin/$svc"
done

systemctl daemon-reload
systemctl enable --now centcore centstorage
systemctl enable --now \
    centreon-centacl.timer \
    centreon-downtime-manager.timer \
    centreon-event-report-builder.timer \
    centreon-dashboard-builder.timer \
    centreon-log-analyser.timer \
    centreon-nagios-perf-trace.timer \
    centreon-storage-purge.timer

apache2ctl configtest
systemctl enable apache2
systemctl restart apache2
```

## Local SNMP checks

The initial Central poller configuration uses SNMP for its Load, Memory and Disk checks. Configure a read-only community bound to loopback before exporting the configuration.

```bash
snmpcommunity=$(openssl rand -hex 16)
sed -i -E '/^[[:space:]]*rocommunity6?[[:space:]]+public[[:space:]]/s/^/# /' /etc/snmp/snmpd.conf
printf '\nview centreon included .1.3.6.1\nrocommunity %s 127.0.0.1 -V centreon\n' \
    "$snmpcommunity" >> /etc/snmp/snmpd.conf
systemctl enable --now snmpd
systemctl restart snmpd
mariadb -u root centreon <<SQL
UPDATE host SET host_snmp_community='$snmpcommunity', host_snmp_version='2c'
WHERE host_name='Centreon-Server' AND host_address='127.0.0.1';
SQL
```

Configure SNMPv3 or a restricted community and source address for remote clients. Do not set `disableAuthorization yes` for snmptrapd; configure explicit authorization if traps are required. The optional Centreon trap daemon and its RPM init script require a separate Debian adaptation.

## Verify installation

```bash
systemctl --failed
systemctl status mariadb nagios4 ndo2db centcore centstorage apache2 snmpd --no-pager
systemctl list-timers 'centreon-*'
runuser -u nagios -- /usr/sbin/nagios4 -v /etc/nagios4/nagios.cfg
runuser -u centreon -- /usr/sbin/nagios4stats -c /etc/nagios4/nagios.cfg
curl -fsSI http://127.0.0.1/centreon/
```

For remote testing, forward the local HTTP port over SSH (the Apache configuration allows local requests only):

```bash
ssh -L 8080:127.0.0.1:80 user@debian-server
```

Open <http://localhost:8080/centreon/> and sign in as `admin` with the generated web password in `/root/centreon-install-passwords`. Change it after login. In **Configuration → Pollers**, export the Central poller. Generate the files and run the Nagios validation before moving them into place and reloading the poller. The local export keeps `/etc/nagios4/ndo2db.cfg` under system administration. Change this file directly if the NDO daemon settings need updating.

After the first scheduled checks, verify the current service status and the metrics count.

```bash
mariadb -u root <<'SQL'
SELECT o.name1 AS host, o.name2 AS service, s.current_state, s.output
FROM centreon_status.nagios_servicestatus AS s
JOIN centreon_status.nagios_objects AS o ON o.object_id = s.service_object_id
WHERE o.is_active = 1;
SELECT COUNT(*) AS metrics FROM centreon_storage.metrics;
SQL
```

The pinned revisions were tested on Debian 13.8 with MariaDB 11.8.9, Nagios 4.4.6, PHP 8.4.28 and GCC 14.2. Additional plugins may require their own dependencies.
