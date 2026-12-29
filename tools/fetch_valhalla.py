#!/usr/bin/env python3
"""Write addons/valsynth/data/valhalla.txt from the public Valhalla recipe database.

Reads the eight craft lists, then one page for each recipe that is new or whose skill levels differ
from data/recipes.txt, one request a second. Pages are kept in the cache folder, so a rerun only
fetches what is missing.

    python tools/fetch_valhalla.py CACHE_DIR [--all] [--keyitems path/to/keyitems.lua]
    [--sql path/to/dsp/sql]

--sql names the server's item tables. The site does not mark desynths, so a recipe that recipes.txt
does not have is taken as one when its only ingredient is a weapon, armor or furnishing.
--all reads every listed recipe, which also finds changed ingredients and results.
"""
import argparse, collections, html, pathlib, re, subprocess, sys, time

ROOT = pathlib.Path(__file__).resolve().parents[1]
DATA = ROOT / 'addons' / 'valsynth' / 'data'
SITE = 'https://db.valhalla.group/'
# recipes.txt column order, and the database's skill number for each craft list.
CRAFTS = ['Woodworking', 'Smithing', 'Goldsmithing', 'Clothcraft', 'Leathercraft', 'Bonecraft', 'Alchemy', 'Cooking']
COLUMN = {1: 6, 2: 5, 3: 3, 4: 7, 5: 2, 6: 4, 7: 1, 8: 0}
ELEMENTS = ['Fire', 'Ice', 'Wind', 'Earth', 'Lightning', 'Water', 'Light', 'Dark']
HQ_CRYSTALS = ['Inferno', 'Glacier', 'Cyclone', 'Terra', 'Plasma', 'Torrent', 'Aurora', 'Twilight']


def get(cache, name, path):
    file = cache / (name + '.html')
    if file.exists():
        return file.read_text(encoding='utf-8', errors='replace')
    time.sleep(1)
    for attempt in (1, 2, 3):
        run = subprocess.run(['curl', '-sS', '--fail', '--max-time', '90', SITE + path], capture_output=True)
        if run.returncode == 0 and b'Valhalla DB' in run.stdout:
            file.write_bytes(run.stdout)
            return run.stdout.decode('utf-8', 'replace')
        time.sleep(15 * attempt)
    sys.exit('The site is not answering as expected at %s; stopping.' % path)


def parse_page(text):
    cells = dict(re.findall(r'<tr><td>([^<]+)</td><td>([^<]*)</td></tr>', text))
    a, b = text.find('>Ingredients</h3>'), text.find('>Results</h3>')
    if a < 0 or b < 0 or 'Crystal' not in cells:
        return None
    ingredients = [int(x) for x in re.findall(r'item_display\.php\?id=(\d+)', text[a:b])]
    results = [(int(i), int(q)) for i, q in
               re.findall(r"item_display\.php\?id=(\d+)'>.*?</a></td><td>(\d+)</td>", text[b:], re.S)]
    return cells, ingredients, results


def main():
    args = argparse.ArgumentParser()
    args.add_argument('cache', type=pathlib.Path)
    args.add_argument('--all', action='store_true')
    args.add_argument('--keyitems', type=pathlib.Path)
    args.add_argument('--sql', type=pathlib.Path)
    args = args.parse_args()
    gear = set()
    if args.sql:
        for table in ('item_armor', 'item_weapon', 'item_furnishing'):
            text = (args.sql / (table + '.sql')).read_text(encoding='utf-8', errors='replace')
            gear.update(int(i) for i in re.findall(r'VALUES \((\d+),', text))
    args.cache.mkdir(parents=True, exist_ok=True)

    base = {}
    for line in (DATA / 'recipes.txt').read_text(encoding='utf-8').splitlines():
        if line[:1].isdigit():
            f = line.split(';')
            base[int(f[0])] = f

    listed = {}
    for skill in range(1, 9):
        text = get(args.cache, 'list%d' % skill, 'synth.php?skill=%d' % skill)
        for i, level in re.findall(r"synth_display\.php\?id=(\d+)'>.*?</a></td>\s*<td>\s*(\d+)", text, re.S):
            listed.setdefault(int(i), {})[COLUMN[skill]] = int(level)

    def differs(i):
        if i not in base:
            return True
        skills = [int(x) for x in base[i][3].split(',')]
        return any(skills[c] != level for c, level in listed[i].items())

    wanted = sorted(i for i in listed if args.all or differs(i))
    print('%d recipes listed, %d to read' % (len(listed), len(wanted)), flush=True)

    pages, skipped = {}, []
    for n, i in enumerate(wanted, 1):
        page = parse_page(get(args.cache, str(i), 'synth_display.php?id=%d' % i))
        if page:
            pages[i] = page
        else:
            skipped.append((i, 'no recipe on the page'))
        if n % 100 == 0:
            print('%d read' % n, flush=True)

    # Key item names to ids: from recipes both sources have, then the server's key item list.
    votes = collections.defaultdict(collections.Counter)
    for i, (cells, _, _) in pages.items():
        if i in base and base[i][2] != '0':
            votes[cells.get('Key Item', 'None')][base[i][2]] += 1
    keyitems = {name: c.most_common(1)[0][0] for name, c in votes.items() if name != 'None'}
    listed_names = {}
    if args.keyitems:
        for name, i in re.findall(r'^(\w+)\s*=\s*(\d+);', args.keyitems.read_text(encoding='utf-8', errors='replace'), re.M):
            listed_names[name] = i

    out, new, changed, ingredients_changed = [], 0, 0, 0
    for i, (cells, ingredients, results) in sorted(pages.items()):
        key = cells.get('Key Item', 'None')
        key_id = '0' if key == 'None' else keyitems.get(key) or listed_names.get(re.sub(r'\W+', '_', key.upper()).strip('_'))
        crystal = cells['Crystal'].replace(' Crystal', '')
        hq = cells.get('HQ Crystal', '').replace(' Crystal', '')
        if key_id is None:
            skipped.append((i, 'unknown key item ' + key))
            continue
        if crystal not in ELEMENTS or not ingredients or len(ingredients) > 8 or len(results) != 4:
            skipped.append((i, 'unexpected layout'))
            continue
        crystals = [4096 + ELEMENTS.index(crystal)]
        crystals.append(4238 + HQ_CRYSTALS.index(hq) if hq in HQ_CRYSTALS else crystals[0])
        join = lambda values: ','.join(str(v) for v in values)
        same_items = i in base and sorted(int(x) for x in base[i][5].split(',')) == sorted(ingredients)
        desynth = len(ingredients) == 1 and ingredients[0] in gear
        line = [str(i), base[i][1] if same_items else '0' if desynth else '1', key_id,
                join(int(cells.get(c, '0') or 0) for c in CRAFTS), join(crystals),
                join(sorted(ingredients)), join(r[0] for r in results), join(r[1] for r in results)]
        if i in base:
            if not same_items:
                ingredients_changed += 1
            elif (base[i][2], base[i][3], base[i][4].split(',')[0], base[i][6], base[i][7]) == (
                    line[2], line[3], str(crystals[0]), line[6], line[7]):
                continue
            changed += 1
        else:
            new += 1
        out.append(';'.join(line))

    header = ['# Recipes from db.valhalla.group that are new or differ from recipes.txt.',
              '# Generated by tools/fetch_valhalla.py; put your own corrections in overrides.txt.']
    (DATA / 'valhalla.txt').write_text('\n'.join(header + out) + '\n', encoding='utf-8', newline='\n')
    print('wrote %d new and %d changed recipes (%d of them with other ingredients)' % (new, changed, ingredients_changed))
    print('skipped %d: %s' % (len(skipped), skipped[:40]))
    print('%d recipes.txt ids are not listed on the site' % sum(i not in listed for i in base))


if __name__ == '__main__':
    main()
