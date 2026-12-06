#!/bin/bash
# all.sh: prepare the guest, then run the encryption scenarios. Logs: /tmp/prepare.log, /tmp/encrypt-test.log
RIG=${RIG:-$HOME/vmrig}; export RIG
HERE=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
bash "$HERE/prepare.sh" > /tmp/prepare.log 2>&1 || { echo "prepare failed" >> /tmp/encrypt-test.log; exit 1; }
bash "$HERE/encrypt-test.sh" > /tmp/encrypt-test.log 2>&1
