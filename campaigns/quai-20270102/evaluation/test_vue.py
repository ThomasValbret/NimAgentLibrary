"""Contrôle du tableau hors ligne aux largeurs d'ordinateur et de téléphone."""
import json
from pathlib import Path
from playwright.sync_api import sync_playwright
ROOT=Path(__file__).resolve().parents[1]
with sync_playwright() as p:
 b=p.chromium.launch(headless=True,executable_path='/usr/bin/chromium',args=['--no-sandbox'])
 for width in [1400,390]:
  tab=b.new_page(viewport=dict(width=width,height=1000),offline=True)
  errors=[]
  tab.on("pageerror",lambda e: errors.append(str(e)))
  tab.goto((ROOT/'quai.html').as_uri())
  for m in ['luna','deep']:
   tab.select_option('#model',m)
   for tree in ['court','chargé']:
    tab.select_option('#env',tree)
    assert tab.locator('#lines tr').count()==7 and tab.locator('#chart g').count()==7
    tab.locator('#lines button').nth(3).click()
    assert tab.locator('#lines button').nth(3).inner_text() in tab.locator('#detail h2').inner_text()
  assert tab.evaluate('document.documentElement.scrollWidth <= innerWidth+1')
  tab.locator('#goto').click()
  for f in (ROOT/'agents').glob('*.nim'):
   tab.select_option('#source',f.stem)
   assert tab.locator('#nim').text_content()==f.read_text()
  tab.locator('[data-page=sdk]').click()
  assert tab.locator('#inventory tr').count()==320
  tab.fill('#q','Hashline')
  assert 0<tab.locator('#inventory tr').count()<320
  tab.fill('#q','')
  tab.select_option('#scope','Objet différentiel')
  assert tab.locator('#inventory tr').count()==8
  assert tab.evaluate('document.documentElement.scrollWidth <= innerWidth+1')
  assert not errors,errors
  print(width,'px · 4 blocs, 9 sources et 320 fiches validés')
  tab.close()
 b.close()
