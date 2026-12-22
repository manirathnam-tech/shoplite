#!/bin/bash

OUT=~/shoplite/reports/health-$(date +%F-%H%M%S).txt
mkdir -p ~/shoplite/reports

echo "===uptime===" >> "$OUT"

uptime >> "$OUT"
nproc >> "$OUT"

echo "===available space===" >> "$OUT"

free -h >> "$OUT"

echo "===free space on every mounted filesystem===" >> "$OUT"

df -h >> "$OUT"

echo "===total size of the folders /srv/shoplite/data and /var/log/nginx===" >> "$OUT"

sudo du -sh /srv/shoplite/data /var/log/nginx >> "$OUT"

echo "===processes and their details running right now===" >> "$OUT"

top -b -n1 | head -20 >> "$OUT"

echo "===active status of shoplite-worker shoplite-api and nginx===" >> "$OUT"

systemctl is-active shoplite-worker shoplite-api nginx >> "$OUT"
