"""Réconcilier hors ligne les lectures du SDK, les enregistrements et les compteurs."""
import csv,json,zipfile,subprocess,sys
from exporter import ROOT,read,encoded,digest
from mesurer import save
def table(name):
    return [r for suffix in ('','-N') for r in csv.DictReader((ROOT/(name+suffix+'.csv')).open(encoding='utf-8-sig'))]
def main():
    report=[];links=[];totals=0
    regenerate='--relire' in sys.argv
    for row in table('mesures'):
        code=row['id']
        with zipfile.ZipFile(ROOT/'echanges'/(code+'.zip')) as z:
            journal=z.read('journal.jsonl')
            log=list(map(json.loads,journal.splitlines()))
            file=ROOT/'lectures'/(code+'.json')
            if regenerate:
                out=subprocess.check_output([ROOT/'bin/relire'],input=journal)
                if file.exists():assert json.loads(out)==read(file)
                else:file.write_bytes(out)
            x=read(file)
            v=x['validation'];rc=x['receipts'];react=x['react']
            assert v['decision']=='trdValid' and not v['warnings'] and not v['findings']
            assert not any(v[k] for k in ['replayExecutedTools','replayReadFilesystem','replayAttemptedPromotion'])
            assert react['complete'] and len(log)==react['events'] and x['indeterminate']==0
            records=list(map(json.loads,z.read('records.jsonl').splitlines()))
            stored=[r['data'] for r in records if r.get('kind')=='srkJournalEvent']
            assert len(stored)==len(log)
            trim=lambda e:{k:v for k,v in e.items() if k not in ('seqNo','diagnosticMode')}
            assert all(trim(a)==trim(b) for a,b in zip(stored,log))
            acts=[e['actionId'] for e in log if e['kind']=='jekToolRequested']
            results=[r['action'] for r in records if 'result' in r]
            assert len(acts)==len(set(acts))==len(results)==int(row['outils']) and set(acts)==set(results)
            assert x['tools']+int(row['refus'])==len(acts)
            book=json.loads(z.read('registre.json'))
            captures=list(map(json.loads,z.read('captures.jsonl').splitlines())) if code[0]=='N' else []
            assert len(rc)==len(book)==len({r['reservationId'] for r in rc})
            assert x['inferences']==int(row['reçus']) and x['input']==int(row['entrée']) and x['output']==int(row['sortie'])
            assert len(captures)==(len(rc) if code[0]=='N' else 0)
            for i,(r,b) in enumerate(zip(rc,book),1):
                assert i==b['n'] and r['source']=='http_transport'
                assert r['httpCode']==(200 if b['state']=='ok' else 400)
                if b['state']=='ok':
                    assert r['usage']['ucInput']==b['i'] and r['usage']['ucOutput']==b['o']
                else:assert b['state']=='cost' and not r['usage']
                if captures:
                    c=captures[i-1]
                    assert c['attemptId']==r['reservationId']
                    assert all(c[k]==r[k] for k in ['sessionId','runId','httpCode'])
                    assert c['requestBody'].encode()==z.read(f'{i:04}.sdk')
                    if b['state']=='ok':assert c['responseBody'].encode()==z.read(f'{i:04}.reply')
                links.append(dict(id=code,n=i,source='SDK' if captures else 'guichet',session=r['sessionId'],
                    run=r['runId'],action=r['actionId'],reçu=r['attemptId'],réservation=r['reservationId'],
                    http=r['httpCode'],état=b['state'],requête_sdk=digest(z.read(f'{i:04}.sdk')),
                    requête_transmise=b.get('q',''),réponse_distante=b.get('r',''),usd=b['amount']/1e9))
                totals+=b['amount']
            report.append(dict(id=code,validation=v['decision'],événements=len(log),complet=react['complete'],
                       tentatives=len(rc),captures=len(captures),réponses=x['inferences'],refus_coût=int(row['plafond']),
                       demandes=len(acts),exécutions=x['tools'],retours=len(results),indéterminés=x['indeterminate'],
                       métacognition=len(x['metacognition']),entrée=x['input'],sortie=x['output']))
    assert len(report)==18 and len(links)==475 and 13856356666+totals<=17500000000
    for name,rows in [('audit.csv',report),('appels.csv',links)]:
        path=ROOT/name
        if not path.exists():save(path,rows)
        else:
            assert list(csv.DictReader(path.open(encoding='utf-8-sig')))==[{k:str(v) for k,v in r.items()} for r in rows]
    print('USD',totals/1e9,{k:sum(r[k] for r in report) for k in report[0] if isinstance(report[0][k],int) and k!='complet'})
if __name__=='__main__':main()
