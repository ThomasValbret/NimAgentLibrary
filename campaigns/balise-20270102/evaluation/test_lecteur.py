"""Contrôle du lecteur hors ligne dans Chromium."""
from pathlib import Path
from playwright.sync_api import sync_playwright
ROOT=Path(__file__).resolve().parents[1]
with sync_playwright() as pw:
    browser=pw.chromium.launch(headless=True,executable_path='/usr/bin/chromium',args=['--no-sandbox'])
    p=browser.new_page(viewport=dict(width=1350,height=900))
    errors=[];network=[]
    p.on('pageerror',lambda e:errors.append(str(e)))
    p.on('request',lambda r:network.append(r.url) if r.url.startswith('http') else None)
    p.goto((ROOT/'balise.html').as_uri())
    assert p.locator('#list button').count()==18
    assert '72 retours' in p.inner_text('#numbers') and 'artifactRead' in p.text_content('#out')
    p.click('#next')
    assert 'Refus' in p.text_content('#answer')
    p.click('#prev')
    assert '24 / 25' in p.inner_text('#pos')
    assert p.evaluate("""() => {
      let n=0;
      for(let [k,u] of Object.entries(runs)) {
        load(k,1);
        for(let i=1;i<=u.c.length;i++){
          $('turn').value=i;render();n++;
          if(!$('in').textContent || !$('out').textContent || !$('src').textContent.startsWith('import nimagent'))return -1;
        }
      }
      return n
    }""")==475
    p.select_option('#jump','B11-1')
    assert '[TASK GOAL]\n\n' in p.text_content('#in')
    p.select_option('#which','1')
    assert (ROOT/'mission.txt').read_text().strip() in p.text_content('#in')
    p.set_viewport_size(dict(width=375,height=790))
    p.select_option('#jump','N32-12')
    assert '0 outils proposés' in p.text_content('#numbers')
    assert p.evaluate('document.documentElement.scrollWidth<=375')
    assert not errors and not network,(errors,network)
    browser.close()
    print('475 tentatives, navigation, écran étroit, zéro requête réseau.')
