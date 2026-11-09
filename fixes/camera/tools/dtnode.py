#!/usr/bin/env python3
"""Print complete DT node blocks from the added (+) lines of a patch.
usage: dtnode.py patchfile 'regex-of-node-header' [...]"""
import re, sys
lines = []
for l in open(sys.argv[1], encoding='utf-8', errors='replace'):
    if l.startswith('+') and not l.startswith('+++'):
        lines.append(l[1:].rstrip('\n'))
for pat in sys.argv[2:]:
    rx = re.compile(pat)
    for i, l in enumerate(lines):
        if rx.search(l) and l.rstrip().endswith('{'):
            depth = 0
            for j in range(i, len(lines)):
                depth += lines[j].count('{') - lines[j].count('}')
                print(lines[j])
                if depth <= 0:
                    break
            print()
            break
