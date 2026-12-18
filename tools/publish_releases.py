# Publish GitHub Releases (one per tag) with the compiled .ex5 and source .mq5 from dist/<tag>/.
# 1) bash tools/build_release.sh vX.YY   2) add the tag to TAGS below
# 3) GHTOK=<token> python tools/publish_releases.py .
#    (token from: printf 'protocol=https\nhost=github.com\n\n' | git credential fill)
# Existing releases are updated (notes), missing assets are uploaded. Last tag is marked latest.
import json, os, re, sys, urllib.request, urllib.error
root = sys.argv[1]
tok = os.environ['GHTOK']
API = 'https://api.github.com/repos/roseshayan/NewStrategyFathi'
H = {'Authorization': 'Bearer ' + tok, 'Accept': 'application/vnd.github+json', 'User-Agent': 'release-script'}
def req(method, url, data=None, ctype='application/json'):
    h = dict(H); body = None
    if data is not None:
        body = data if isinstance(data, bytes) else json.dumps(data).encode()
        h['Content-Type'] = ctype
    r = urllib.request.Request(url, data=body, headers=h, method=method)
    try:
        with urllib.request.urlopen(r) as f: return f.status, json.loads(f.read() or b'null')
    except urllib.error.HTTPError as e: return e.code, json.loads(e.read() or b'null')
cl = open(os.path.join(root, 'CHANGELOG.md'), encoding='utf-8').read().replace('\r\n', '\n')
secs = dict((m.group(1), m.group(2).strip()) for m in re.finditer(r'## \[(\d+\.\d+)\][^\n]*\n(.*?)(?=\n## \[|\Z)', cl, re.S))
tags = ['v1.00','v1.01','v1.02','v1.03','v1.04','v1.05','v1.06']
for t in tags:
    v = t[1:]
    notes = secs.get(v, '')
    body = (notes + '\n\n---\n**نصب:** فایل `FathiShadowFlip_' + t + '.ex5` را دانلود کن و در پوشه `MQL5\\Experts` متاتریدر ۵ بگذار (File ← Open Data Folder)، بعد در Navigator روی Expert Advisors راست‌کلیک ← Refresh.\n'
            'فایل `.mq5` سورس همین نسخه است.\n\n> هشدار: این ربات قبل از استفاده روی حساب واقعی باید روی دمو و با بک‌تست real ticks بررسی شود.\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)')
    st, rel = req('GET', API + '/releases/tags/' + t)
    if st == 200:
        print(t, 'exists, updating'); st, rel = req('PATCH', API + '/releases/' + str(rel['id']), {'body': body})
    else:
        st, rel = req('POST', API + '/releases', {'tag_name': t, 'name': 'FathiShadowFlip ' + t, 'body': body,
                                                  'make_latest': 'true' if t == tags[-1] else 'false'})
    if st not in (200, 201): print(t, 'FAILED', st, rel); sys.exit(1)
    have = {a['name'] for a in rel.get('assets', [])}
    up = rel['upload_url'].split('{')[0]
    for ext in ('ex5', 'mq5'):
        name = 'FathiShadowFlip_%s.%s' % (t, ext)
        if name in have: continue
        data = open(os.path.join(root, 'dist', t, 'FathiShadowFlip.' + ext), 'rb').read()
        s2, a = req('POST', up + '?name=' + name, data, 'application/octet-stream')
        print(t, name, s2)
    print(t, rel['html_url'])
