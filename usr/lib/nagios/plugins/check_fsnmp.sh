#!/bin/bash

##############################################################################
#       Author : G. Lucas                                                    #
#       Date : 04-11-2007                                                    #
#       Purpose : makes SNMP check and returns perfdata compatible format    #
#       Dependances : net-snmp                                               #
#       Version : 0.1b                                                       #
##############################################################################

#####################################################################
# 1 - init des variales

SNMP_PATH=/usr/bin

MA_VERSION="check_fsnmp version 0.01b (april 11 2007) "

PLUGIN_PATH=/usr/lib/nagios/plugins

#HOST=
#OID=
COMMUNITY=public
#LABEL=
#METRIC=
DEFAULT_METRIC="?"
RESULT=""
RETURN=""
NAGIOS_OUT=""
PERFDATA_OUT=""
#CRITICAL=
#WARNING=
#REGEX=
VERSION=1
#NO_PERFDATA=
#RETURN_CODE=

#######################################################################
# 2 - init des options

for i in $@; do
 case $1 in
      --help|-h)
              echo "use: check_fsnmp <-H|--host> <-o|--oid> [-C|--community] [-2] [-l|--label] [-m|--metric]"
              echo "                  [-c|--critical] [-w|--warning] [-r|--regex] [--no-perfdata] [--speed]"
              echo ""
              echo "  -H|--host       : host address or name (required)"
              echo "  -o|--oid        : snmp oid to check (required) \"o1 o2 ...\""
              echo "  -C|--community  : snmp community (default : public)"
              echo "  -2              : use snmp version 2 (default : 1)"
              echo "  -l|--label      : human readable label matching oid (default : oid name) \"l1 l2 ...\" [perfdata]"
              echo "  -m|--metric     : oid data metric (default : $DEFAULT_METRIC) \"m1 m2 ...\" [perfdata]"
              echo "  -c|--critical   : critical level (default : none -> no critical) \"c1 c2 ...\" [perfdata]"
              echo "  -w|--warning    : warning level (default : none -> no warning) \"w1 w2 ...\" [perfdata]"
              echo "  --no-perfdata   : do not use perfdata (optional)"
              echo "  --speed         : store previous values and compute speed between two checks"
              echo "  -r|--regex      : regular expression that answer should match to be ok (optional) [no-perfdata]"
              echo ""
              echo "  -v|--version : print version"
              echo "  -h|--help : show this help message"
              echo ""
              echo "exemple: check_fsnmp -H localhost -o \"1.3.1.0 1.3.2.0\" -m \"MB kbps\" -l \"size traffic_in\""
              echo "exemple: check_fsnmp -H localhost -o \"1.3.7.0 1.3.9.0\" -r \"Netopia '.*[0-9]$'\" --no-perfdata"
              echo ""
              echo "if no numerical data use --no-perfdata option"
              exit 3;;
      --label|-l)
              shift
              LABEL=($1)
              shift;;
      --metric|-m)
              shift
              METRIC=($1)
              shift;;
      --oid|-o)
              shift
              OID=($1)
              shift;;
      --community|-C)
              shift
              COMMUNITY=$1
              shift;;
      -2)
              shift
              VERSION=2c;;
      --host|-H)
              shift
              HOST=$1
              shift;;
      --warning|-w)
              shift
              WARNING=($1)
              shift;;
      --critical|-c)
              shift
              CRITICAL=($1)
              shift;;
      --regex|-r)
              shift
              REGEX=($1)
              shift;;
      --no-perfdata)
              NO_PERFDATA=1
              shift;;
      --speed)
              SPEED=1
              shift;;
      -v|--version)
              echo "$MA_VERSION using :"
              echo `$SNMP_PATH/snmpget --version`
              exit 3;;
      [^-]*)
              echo unknown option $1, use: check_fsnmp --help
              exit 3;;
 esac
done


#echo "$SNMP_PATH/snmpget -v $VERSION -c $COMMUNITY  $HOST $OID"

#########################################################################
# 3 -  commandes snmpget pour chaque oid et stockage dans des tableaux

i=0
while [ -n "${OID[$i]}" ]; do
      RESULT[$i]="`$SNMP_PATH/snmpget -v $VERSION -c $COMMUNITY $HOST ${OID[$i]} -Os 2>&1`"
      RETURN[$i]="$?"
      i=`expr $i + 1`
done

#i=0
#while [ -n "${OID[$i]}" ]; do
#       echo "${RESULT[$i]}:${RETURN[$i]}"
#       i=`expr $i + 1`
#done

#                $? : 0=ok  1=erreur_format  2=erreur_reponse
#                format de retour :      ssIndex.0 = INTEGER: 1
#       echo "$RESULT"


i=0
while [ -n "${OID[$i]}" ]; do
       if [ -z "${LABEL[$i]}" ]; then
              LABEL[$i]=`expr "$RESULT" : '\([^\ ]*\).0 '`
      fi
      if [ -z "${METRIC[$i]}" ]; then
              METRIC[$i]="$DEFAULT_METRIC"
      fi
      case ${RETURN[$i]} in
              0)
                      OLD_VALUE=0
                      TIME=1
                      TIMENOW=`date +%s`
                      if [ -n "$SPEED" ]; then
                         if [ -s /tmp/${HOST}_${OID[$i]} ]; then
                            j=0
                            VAL=
                            for V in `cat /tmp/${HOST}_${OID[$i]}`; do
                               VAL[$j]=$V
                               j=$(($j + 1))
                            done
                            OLD_VALUE=${VAL[1]}
                            TIME=$(($TIMENOW - ${VAL[0]}))
                         fi
                      fi
                      if [ -z "$NO_PERFDATA" ]; then
                              NEWVALUE=`expr "${RESULT[$i]}" : '.*= [A-Z|a-z|0-9]*: \([0-9]*\)$'`
                              if [ -z "$NEWVALUE" ]; then
                                      echo "use --no-perfdata option when checking not numerical results"
                                      exit 3
                              fi
                              VALUE=$(( ($NEWVALUE - $OLD_VALUE) / $TIME))
                              if [ "$OLD_VALUE" -ge "$NEWVALUE" ]; then
                                 VALUE=0
                              fi
                               PERFDATA_OUT="$PERFDATA_OUT${LABEL[$i]}=$VALUE${METRIC[$i]};${CRITICAL[$i]};${WARNING[$i]}; "

                              C=0
                              W=0
                              if [ -n "${WARNING[$i]}" -a -n "${CRITICAL[$i]}" ]; then
                                      if [ "$VALUE" -ge "${WARNING[$i]}" ]; then
                                              W=1
                                      fi
                                      if [ "$VALUE" -ge "${CRITICAL[$i]}" ]; then
                                              C=1
                                      fi
                                      if [ "$W" -eq "1" -a "$C" -eq "0" ]; then
                                              NAGIOS_OUT="$NAGIOS_OUT${LABEL[$i]}:WARNING-$VALUE>${WARNING[$i]}${METRIC[$i]} "
                                              if [ "$RETURN" -lt "2" ]; then
                                                      RETURN=1
                                              fi
                                      fi
                                      if [ "$C" -eq "1" ]; then
                                              NAGIOS_OUT="$NAGIOS_OUT${LABEL[$i]}:CRITICAL-$VALUE>${CRITICAL[$i]}${METRIC[$i]} "
                                              RETURN=2
                                      fi
                              fi
                              if [ "$C" -eq "0" -a "$W" -eq "0"  ]; then
                                      NAGIOS_OUT="$NAGIOS_OUT${LABEL[$i]}:OK-$VALUE${METRIC[$i]} "
                              fi
                      else
                              NEWVALUE=`expr "$RESULT" : '.*= [A-Z|a-z|0-9]*: \(.*\)'`
                              VALUE=$(( ($NEWVALUE - $OLD_VALUE) / $TIME))
                              if [ "$OLD_VALUE" -ge "$NEWVALUE" ]; then
                                 VALUE=0
                              fi
                              if [ -n "${REGEX[$i]}" ]; then
                                      R=`expr "$VALUE" : ".*${REGEX[$i]}"`
                                      if [ "$R" -eq "0" ]; then
                                              NAGIOS_OUT="$NAGIOS_OUT${LABEL[$i]}:CRITICAL-$VALUE no regex match "
                                              RETURN=2
                                      else
                                              NAGIOS_OUT="$NAGIOS_OUT${LABEL[$i]}:OK-$VALUE "
                                      fi
                              else
                                      NAGIOS_OUT="$NAGIOS_OUT${LABEL[$i]}:OK-$VALUE "
                              fi
                      fi
                      if [ -n "$SPEED" ]; then
                         echo "$TIMENOW $NEWVALUE" > /tmp/${HOST}_${OID[$i]}
                      fi
                      ;;
              1)      NAGIOS_OUT="$NAGIOS_OUT${LABEL[$i]}:UNKNOWN-${RESULT[$i]} "
                      if [ "$RETURN" != "2" ]; then
                              RETURN=3
                      fi
                      ;;
              2)      NAGIOS_OUT="$NAGIOS_OUT${LABEL[$i]}:CRITICAL-${RESULT[$i]} "
                      RETURN=2
                      ;;
      esac
      i=`expr $i + 1`
done

if [ -z "$NO_PERFDATA" ]; then
       echo "$NAGIOS_OUT | $PERFDATA_OUT"
else
       echo "$NAGIOS_OUT"
fi

exit $RETURN

