#!/bin/sh
# vim:et:ft=sh:sts=2:sw=2
#
# shunit2 unit test for running subset(s) of tests based upon junit XML time-specific fields.
#
# Copyright 2023 AxxonSoft. All Rights Reserved.
# Released under the Apache 2.0 license.
# http://www.apache.org/licenses/LICENSE-2.0
#
# https://github.com/kward/shunit2
#
# Disable source following.
#   shellcheck disable=SC1090,SC1091

# These variables will be overridden by the test helpers.
stdoutF=""
stderrF=""

# Load test helpers.
. ./shunit2_test_helpers

# Run test and check test finished correctly.
commonRunAndCheck() {
  _common_test_should_succeed=true
  _common_test_succeed=true

  # No options after `+format`: BSD `date` rejects them (L007).
  _common_testStartStamp="$(date -u '+%Y-%m-%dT%H:%M:%S+0000')"
  _common_testStartSeconds="$(${__SHUNIT_CMD_DATE_SECONDS})"

  ( th_execShell "${unittestF}" -- "--output-junit-xml=${currentXmlF}" >"${stdoutF}" 2>"${stderrF}" ) || {
    _common_test_succeed=false
  }

  _common_testEndSeconds="$(${__SHUNIT_CMD_DATE_SECONDS})"
  _common_testDuration="$(${__SHUNIT_CMD_CALC} "${_common_testEndSeconds}" - "${_common_testStartSeconds}")"

  assertEquals "Test exit status" "${_common_test_should_succeed}" "${_common_test_succeed}"

  if ! grep '^Ran [0-9]* test' "${stdoutF}" >/dev/null; then
    fail 'test count message was not generated'
    th_showOutput
  fi
}

commonCompareTimes() {
  _common_testDurationPatched="${_common_testDuration}"

  # A whole-second clock can measure a short run as 0 seconds (L005), so allow
  # 0 for the times it measured.
  _common_outerZero=1
  if th_isNanoseconds "$(date '+%N')"; then
    _common_outerZero=0
  fi
  _common_innerZero=1
  if th_isNanoseconds "$(th_execShell -c "date '+%N'")"; then
    _common_innerZero=0
  fi

  # Busybox'es ash (date with 1 second precision) test with GNU sh (date with 1 nanosecond precision) conflicts with time precision.
  # That is why we need to add 1 second to the test duration in this case.
  if [ "${_common_outerZero}" -eq 1 ] && [ "${_common_innerZero}" -eq 0 ]; then
    _common_testDurationPatched="$(${__SHUNIT_CMD_CALC} "${_common_testDurationPatched}" + 1)"
  fi

  _common_executionTimeChecker="$(awk \
      -v externTestDuration="${_common_testDurationPatched}" \
      -v outerZero="${_common_outerZero}" \
      -v innerZero="${_common_innerZero}" '
  BEGIN {
    sumStamps = 0
    isTotalGiven = 0
  }
  /^(.*[[:blank:]])?time="/ {
    # Extract the time value.
    sub(/.*time="/, "")
    sub(/"$/, "")
    sub(/" .*/, "")

    if (isTotalGiven == 1) {
      sumStamps += $0
    } else {
      isTotalGiven = 1
      total = $0
    }
  }
  END {
    error = 0
    if (isTotalGiven == 0) {
      print "No time=\"XXX\" given"
      error = 1
    }
    if (externTestDuration < 0 || (externTestDuration == 0 && outerZero != 1)) {
      print "0 >= externTestDuration =", externTestDuration
      error = 1
    }
    if (total < 0 || (total == 0 && innerZero != 1)) {
      print "0 >= total =", total
      error = 1
    }
    if (sumStamps < 0 || (sumStamps == 0 && innerZero != 1)) {
      print "0 >= sumStamps =", sumStamps
      error = 1
    }
    if (sumStamps > total) {
      print "Sum is larger than total. Sum:", sumStamps, "Total:", total
      error = 1
    }
    if (externTestDuration < total) {
      print "externTestDuration is smaller than total. externTestDuration:", externTestDuration, "Total:", total
      error = 1
    }

    if (error == 0) {
      print "OK"
    } else {
      print "ERROR"
    }
  }
' "${currentXmlF}")"
  unset _common_outerZero
}

testTimeStamp() {
  _test_setUpStampF="${SHUNIT_TMPDIR}/setup_stamp"

  # The time zone is far from UTC, so a local time is caught on a UTC machine.
  # oneTimeSetUp() notes the latest valid start time, then waits, so a time
  # taken later in the run is caught.
  sed 's/^#//' >"${unittestF}" <<EOF
#TZ='XXX+11'; export TZ
#oneTimeSetUp() {
#  date -u '+%Y-%m-%dT%H:%M:%S+0000' >'${_test_setUpStampF}'
#  sleep 2
#}
#testSuccess() {
#  assertEquals 1 1
#}
#SHUNIT_COLOR='none'
#. ${TH_SHUNIT}
EOF

  commonRunAndCheck

  _test_timestamp="$(awk '
    /^(.*[[:blank:]])?timestamp="/ {
      # Extract the timestamp.
      sub(/.*timestamp="/, "")
      sub(/"$/, "")
      sub(/" .*/, "")

      # Print it.
      print
    }' "${currentXmlF}")"

  # Parsing the timestamp back needs `date -d` or `-D`, which BSD `date` lacks
  # (L007). All three stamps are UTC in the same format, so their digits have
  # equal width and compare in time order (as strings in awk).
  assertNotNull 'XML timestamp is empty' "${_test_timestamp}"
  _test_order="$(echo "${_common_testStartStamp} ${_test_timestamp} \
$(cat "${_test_setUpStampF}")" |awk '{
    for (i = 1; i <= 3; i++) gsub(/[^0-9]/, "", $i)
    if ($1 > $2) print "early"; else if ($2 > $3) print "late"; else print "ok"
  }')"
  assertNotEquals 'XML timestamp is so early' 'early' "${_test_order}"
  assertNotEquals 'XML timestamp is so late' 'late' "${_test_order}"
  assertEquals 'XML timestamp order' 'ok' "${_test_order}"
  unset _test_timestamp _test_order _test_setUpStampF
}

testSingleTimePeriod() {
  sed 's/^#//' >"${unittestF}" <<EOF
#testSuccess() {
#  assertEquals 1 1
#}
#SHUNIT_COLOR='none'
#. ${TH_SHUNIT}
EOF

  commonRunAndCheck

  commonCompareTimes

  if ! assertEquals 'OK' "${_common_executionTimeChecker}"; then
    echo "<<<XML output start"
    cat "${currentXmlF}" >&2
    echo "<<<XML output end"
  fi
}

testSumFewTimePeriods() {
  sed 's/^#//' >"${unittestF}" <<EOF
#testSuccess() {
#  assertEquals 1 1
#}
#testSuccess1() {
#  assertEquals 1 1
#}
#testS2() {
#  assertEquals 1 1
#}
#testS333() {
#  assertEquals 1 1
#}
#SHUNIT_COLOR='none'
#. ${TH_SHUNIT}
EOF

  commonRunAndCheck

  commonCompareTimes

  if ! assertEquals 'OK' "${_common_executionTimeChecker}"; then
    echo "<<<XML output start"
    cat "${currentXmlF}" >&2
    echo "<<<XML output end"
  fi
}

testLongSleeps() {
  sed 's/^#//' >"${unittestF}" <<EOF
#testSuccess() {
#  assertEquals 1 1
#}
#testSuccess1() {
#  sleep 3
#  assertEquals 1 1
#}
#testS2() {
#  assertEquals 1 1
#}
#testS333() {
#  sleep 2
#  assertEquals 1 1
#}
#SHUNIT_COLOR='none'
#. ${TH_SHUNIT}
EOF

  commonRunAndCheck

  commonCompareTimes

  if ! assertEquals 'OK' "${_common_executionTimeChecker}"; then
    echo "<<<XML output start"
    cat "${currentXmlF}" >&2
    echo "<<<XML output end"
  fi

  if ! awk "BEGIN {exit !(${_common_testDuration} >= 5)}"; then
    fail "Test duration should be at least 5 seconds"
  fi

  # Expect one test of 2 and one of 3 seconds. A whole-second clock can read
  # one second more (L005), so then 3 and 4 seconds are accepted too.
  _test_sleeps="$(awk -v innerZero="${_common_innerZero}" '
    /^(.*[[:blank:]])?time="/ {
      sub(/.*time="/, "")
      sub(/".*/, "")
      if (n++ == 0) next  # The suite total comes first.
      t = $0 + 0
      if (t >= 2) c2++
      if (t >= 3) c3++
      if (t > max) max = t
    }
    END {
      slack = (innerZero == 1) ? 1 : 0
      if (c2 == 2 && c3 >= 1 && c3 <= 1 + slack && max < 4 + slack) {
        print "OK"
      } else {
        print "c2=" c2 " c3=" c3 " max=" max
      }
    }' "${currentXmlF}")"
  assertEquals 'Must have tests of 2 and 3 seconds duration' \
      'OK' "${_test_sleeps}"
  unset _test_sleeps
}

###
# Nanoseconds are used only if `date +%N` prints digits (L005). Without them,
# busybox prints an empty line and others print `N` or `%N`.
###
testDateNanoseconds() {
  for _test_n in '' 'N' '%N' '123456789'; do
    _test_cmd='date +%s'
    [ "${_test_n}" = '123456789' ] && _test_cmd='date +%s.%N'
    sed 's/^#//' >"${unittestF}" <<EOF
#date() {
#  case "\$1" in
#    +%N) echo '${_test_n}' ;;
#    +%s.%N) echo '1700000000.123456789' ;;
#    *) command date "\$@" ;;
#  esac
#}
#testDateCmd() {
#  echo "date_cmd:\${__SHUNIT_CMD_DATE_SECONDS}"
#}
#SHUNIT_COLOR='none'
#. ${TH_SHUNIT}
EOF

    commonRunAndCheck

    assertEquals "date command for %N='${_test_n}'" "${_test_cmd}" \
        "$(sed -n 's/^date_cmd://p' "${stdoutF}")"
  done
  unset _test_n _test_cmd
}

oneTimeSetUp() {
  th_oneTimeSetUp
  unittestF="${SHUNIT_TMPDIR}/unittest"
  currentXmlF="${SHUNIT_TMPDIR}/current.xml"
}

# Load and run shunit2.
# shellcheck disable=SC2034
[ -n "${ZSH_VERSION:-}" ] && SHUNIT_PARENT=$0
. "${TH_SHUNIT}"
