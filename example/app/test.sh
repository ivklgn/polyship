#!/bin/sh
# Each shortcut file contains a key and a command. A key can have only one owner.
awk '
  seen[$1] {
    print "Duplicate key " $1 " for " seen[$1] " and " $2
    exit 1
  }
  { seen[$1] = $2 }
' shortcuts/*.txt
