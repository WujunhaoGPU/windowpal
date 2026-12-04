#!/usr/bin/env python3
"""List/start/observe full native VPet + OM6 performances; never starts BLE itself."""
import argparse
import json
import time
import urllib.error
import urllib.request
from pathlib import Path

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',help='list, status, stop, cancel, all, boundary-tour or an action ID')
    parser.add_argument('--wait',action='store_true',help='Wait for the complete script/suite and confirmed motor stop')
    parser.add_argument('--port',type=int,default=18766)
    args=parser.parse_args()
    root=Path(__file__).resolve().parents[1]
    token=(root/'.runtime/token').read_text().strip()
    def request(path,method='GET'):
        r=urllib.request.Request(f'http://127.0.0.1:{args.port}/{path}',headers={'Authorization':'Bearer '+token},method=method)
        with urllib.request.urlopen(r,timeout=5) as response:return json.load(response)
    try:
        path={'list':'actions','rope':'play/ropeSkipping','happy':'play/happy'}.get(args.action,args.action if args.action in ['status','telemetry','stop','cancel'] else 'play/'+args.action)
        result=request(path,'GET' if args.action in ['list','status','telemetry'] else 'POST')
        print(json.dumps(result,ensure_ascii=False,indent=2))
        if args.wait and args.action not in ['list','status','telemetry']:
            deadline=time.monotonic()+900
            previous=None
            while time.monotonic()<deadline:
                status=request('status')
                brief=(status.get('action'),status['phase'],status.get('queue'))
                if brief!=previous:print(json.dumps({'action':brief[0],'phase':brief[1],'remaining':brief[2]},ensure_ascii=False),flush=True);previous=brief
                if status['phase']=='fault':raise RuntimeError('Hardware session fault; physical stop may be unconfirmed. Inspect Mac log.')
                if status['phase']=='idle':
                    print(json.dumps(status.get('last'),ensure_ascii=False,indent=2))
                    if status.get('last',{}).get('failed'):return 2
                    return 0
                time.sleep(.25)
            raise RuntimeError('Observation deadline exceeded; use stop and inspect the device.')
    except urllib.error.HTTPError as e:
        try: detail=json.load(e)
        except (ValueError,OSError): detail={'reason':str(e)}
        print('联动未完成：',detail.get('reason') or detail.get('error') or str(e));return 1
    except (urllib.error.URLError,OSError,RuntimeError) as e:
        print('联动未完成：',str(e));return 1
    return 0
if __name__=='__main__':raise SystemExit(main())
