from pathlib import Path
from playwright.sync_api import sync_playwright
from analyse import ROOT,csvdata,GOAL
with sync_playwright() as pw:
    browser=pw.chromium.launch(headless=True,executable_path='/usr/bin/chromium',args=['--no-sandbox'])
    p=browser.new_page(viewport=dict(width=1350,height=900))
    errors=[];network=[]
    p.on('pageerror',lambda e:errors.append(str(e)))
    p.on('request',lambda r:network.append(r.url) if r.url.startswith('http') else None)
    p.goto((ROOT/'escale.html').as_uri())
    assert p.locator('#list button').count()==16
    p.select_option('#jump','end')
    assert p.locator('#next').is_disabled()
    count=p.evaluate("""() => {
      let n=0;
      for(let [k,u] of Object.entries(runs)) {
        load(k,1);
        for(let i=1;i<=u.c.length;i++){
          $('turn').value=i;render();n++;
          if(!$('in').textContent || !$('out').textContent || !$('src').textContent.startsWith('import nimagent'))return -1;
        }
      }
      return n
    }""")
    assert count==len(csvdata('tours.csv'))
    p.click('#E11');p.select_option('#which','1')
    assert GOAL in p.text_content('#in')
    p.set_viewport_size(dict(width=375,height=790))
    p.select_option('#jump','end')
    assert p.evaluate('document.documentElement.scrollWidth<=375')
    assert not errors and not network,(errors,network)
    browser.close()
    print(count,'tentatives vérifiées, navigation locale, aucun accès externe.')
