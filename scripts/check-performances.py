#!/usr/bin/env python3
"""Offline full-interaction checks. This command never connects to OM6."""
import argparse
import importlib.util
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
def run(*args):
    subprocess.run(args, cwd=ROOT, check=True)
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-driver',action='store_true',help='Compile the actual BLE driver without launching it')
    args=parser.parse_args()
    build=ROOT/'.build/performance-checks';build.mkdir(parents=True,exist_ok=True)
    pack=ROOT/'phone/Resources/VPet'
    spec=importlib.util.spec_from_file_location('performances',ROOT/'tools/assets/build_performances.py')
    module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
    # Compare decoded JSON because generated Python tuples encode as JSON arrays.
    assert json.loads(json.dumps(module.build())) == json.loads((pack/'performances.json').read_text()), 'Regenerate performances.json'
    run('npm','test')
    run('python3','-m','unittest','discover','-s','tools/assets','-p','test_*.py','-v')
    run('python3','tools/assets/import_vpet.py','--check')
    run('node','--input-type=module','-e',"""
import {writeFileSync} from 'node:fs';
import {catalog,target} from './brain/performance-catalog.mjs';
const samples=[];
for(const a of catalog.actions) for(let ms=0;ms<=a.durationMs;ms+=25)
  samples.push({id:a.id,t:ms/1000,roll:target(a,ms/1000,'roll').angle,pitch:target(a,ms/1000,'pitch').angle});
writeFileSync('.build/performance-checks/parity.json',JSON.stringify(samples));
""")
    sources=ROOT/'phone/Sources/Pet'
    for name,extra in [('PetAnimationPlayerTests',['PetAnimationPlayer.swift']),('PetPerformanceContractTests',['PetPerformanceCatalog.swift'])]:
        output=build/name
        run('xcrun','swiftc',str(sources/'PetModels.swift'),*[str(sources/x) for x in extra],str(ROOT/'phone/Tests'/f'{name}.swift'),'-o',str(output))
        run(str(output),*[str(pack/'manifest.json')] if name=='PetAnimationPlayerTests' else [str(pack),str(build/'parity.json')])
    if args.build_driver:run('./tools/om6/run-servo','--build-only')
    print('Offline checks passed; physical motion/latency/settling remain separate device checks.')
if __name__=='__main__':main()
