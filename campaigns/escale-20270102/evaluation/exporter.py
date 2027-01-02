"""Exporter la campagne Escale sans accès réseau, après clôture, depuis les originaux privés."""
import argparse, csv, hashlib, io, json, os, re, sys, zipfile
from pathlib import Path
from collections import Counter

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT))
import corpus
GOAL=(ROOT/'mission.txt').read_text(encoding='utf-8').strip()
SENSITIVE=re.compile(rb'(?:\bsk-[a-zA-Z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{28,}|github_pat_[A-Za-z0-9_]{35,}|-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|Bearer [a-zA-Z0-9_.-]{32,}|(?i:ticket)["\s:=\\]{1,14}[\w-]{36,})')
secrets=[]

def load_keys(path):
    # Lire en mémoire les valeurs des fournisseurs, sans jamais les écrire.
    for line in path.read_bytes().splitlines():
        if re.search(rb'(?:OPENAI|OLLAMA)_API_KEY',line,re.I):
            value=re.split(rb'[:=]',line,maxsplit=1)[-1].strip().strip(b'"\x27, ')
            if len(value)>=18:secrets.append(value)
    if len(set(secrets))<2:raise ValueError('Contrôle des identifiants impossible')

def scan(b,name):
    if any(secret in b for secret in secrets) or SENSITIVE.search(b):
        raise RuntimeError('Contrôle de confidentialité à revoir dans '+str(name))

def digest(b):return hashlib.sha256(b).hexdigest()
def encoded(v):return (json.dumps(v,ensure_ascii=False,indent=2)+'\n').encode()
def read(p):return json.loads(p.read_bytes())
def lines(p):return [json.loads(x) for x in p.read_bytes().splitlines()]

def put(z,name,body):
    assert not Path(name).is_absolute() and '..' not in Path(name).parts and name not in z.namelist()
    scan(body,name)
    i=zipfile.ZipInfo(name,(2027,1,2,0,0,0))
    i.external_attr=0o100644<<16
    z.writestr(i,body,compress_type=zipfile.ZIP_DEFLATED,compresslevel=6)
