#!/bin/bash
# ShopLite order worker v2: built to run under systemd.
# Logs go to stdout, so systemd's journal collects them (journalctl -u shoplite-worker).
DIR="${SHOPLITE_DIR:-/srv/shoplite}"
on_term() {
  echo "got SIGTERM, saving 3 pending orders to $DIR/data/queue.txt"
  if echo "order-1001 order-1002 order-1003" > "$DIR/data/queue.txt"; then
    echo "shut down cleanly"; exit 0
  else
    echo "ERROR: could not save pending orders, they are LOST"; exit 1
  fi
}
trap on_term TERM
echo "worker $$ started as $(whoami), dir=$DIR"
while true; do echo "heartbeat"; sleep 5 & wait $!; done
