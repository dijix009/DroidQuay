#!/bin/sh
set -eu
cc -O2 -Wall -Werror -fPIC -shared bridge.c -o bridge.so $(pkg-config --cflags --libs libmtp)
