#!/usr/bin/env python3
"""Run an installed phone's synchronized performance through the local director."""
import argparse
import json
from pathlib import Path
import urllib.request
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('action',choices=['status','happy','rope','stop'])
a=p.parse_args()
root=Path(__file__).resolve().parent.parent
request=urllib.request.Request('http://127.0.0.1:18766/'+a.action,
 headers={'Authorization':'Bearer '+(root/'.runtime/token').read_text().strip()},
 method='GET' if a.action=='status' else 'POST')
print(json.dumps(json.load(urllib.request.urlopen(request,timeout=5)),ensure_ascii=False,indent=2))
