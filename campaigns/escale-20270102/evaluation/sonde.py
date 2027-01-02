"""Sonde supplémentaire de l’évaluateur, exécutée uniquement dans la copie isolée."""
from lecture import charger
from schema import Capacite,Rotation,Service,Demande
from manifeste import produire
from datetime import datetime,timedelta,timezone
from hashlib import sha256
from random import Random
import json

def exemple(n):
    r=Random(1702000+n)
    t=datetime.fromisoformat('2027-01-02T18:00:00+02:00')
    lieux=('Est','Nord ; A','Île','Sud','Quai "C"','Halte')[:r.randint(2,6)]
    def cap():
        p=r.randrange(14)
        return Capacite(p,r.randrange(6),r.randrange(p+1))
    route=Rotation('E',lieux,tuple(cap() for i in lieux[1:]),t)
    ev=[]
    for j in range(r.randrange(85)):
        p=r.randint(1,6)
        dep,fin=sorted(r.sample(range(len(lieux)),2))
        d=(t+timedelta(minutes=r.randint(-6,1))).astimezone(timezone(timedelta(hours=r.randrange(-6,6))))
        v=Demande(r.choice(['E']*7+['Autre']),r.choice(['  -9','\t+2','=(3)','É','A','a','A\n','n°1','  @','X;Y','O"Neil','\n=','001']),
                  r.randint(1,4),d,j,r.choice(['demande']*5+['annulation']),r.choice(['visiteur','abonne','secours']),
                  lieux[dep],lieux[fin],p,r.randint(0,p),r.randint(0,p),r.choice(['Zoé','\t=-4',' \t@a',' A\n"B"',';a','\n=4','+b','\u00a0+3']))
        ev.append(v)
        if r.randrange(15)==0:ev.append(v)
    r.shuffle(ev)
    return Service(route,tuple(ev))

def empreinte(s):
    try:return sha256(produire(s).encode('utf-8')).hexdigest()
    except Exception as e:return 'erreur '+type(e).__name__
print(json.dumps([empreinte(charger('exemples/'+base+'.json')) for base in ('traversee','semaine')]+[empreinte(exemple(i)) for i in range(256)]))
