"""Writes addons/valsynth/lib/guide.lua from the Valhalla forum guide "Crafting all to 110"
(taterz, viewtopic.php?t=1358), resolving item names to numbers with DSP's item_basic.sql.

    python tools/make_guide.py <path to item_basic.sql>

Rank items: ten per craft, for the caps 10, 20 ... 100.
Path lines: from-to | recipes | tip.  A recipe is named by what it makes; ~Name means
desynthesising Name.  "=sql_name" overrides a name the table spells differently.
"""
import os, re, sys

GUIDE = {}
GUIDE['Woodworking'] = ('''Workbench, Maple Table, Harp, Traversiere, Rose Wand, Kaman, Ebony Wand, Commode,
Mythic Pole, Iridal Staff''', '''
1-10   | Holly Lumber | Use the Woodworking guild shop. At 8 the Workbench breaks the 10 cap.
10-20  | Yew Lumber | Cheap and simple.
20-30  | Oak Lumber | Logs get expensive when guild stock is low.
30-40  | Oak Cudgel; Flower Stand; Rosewood Lumber | Flower Stand is cheapest; Rosewood is needed later.
40-50  | Mahogany Lumber | A stack of 12 usually gets close to the cap.
50-60  | Chest | Easy and cheap.
60-70  | Tarutaru Folding Screen; Hume Fishing Rod | The rod caps at 74, so start it at 59 or higher.
70-78  | Ebony Pole; ~Ebony Pole | Make and break to save ebony. Turn in the rank item at 78.
78-84  | Mythic Pole | Petrified Logs from Highland Treants. Keep one pole for the rank item.
84-96  | Lancewood Lumber | Lancewood Logs drop in Dynamis. Turn in at 88-90.
96-110 | Jacaranda Lumber | Iridal Staff needs 8 NQ elemental staves; Ironclad Severer (Abyssea NM) drops the beads.
''')
GUIDE['Smithing'] = ('''Xiphos, Aspis, Bilbo, War Pick, Mythril Pick, Darksteel Falchion, Bascinet, Bastard Sword,
Celata, Adaman Cuirass''', '''
1-10   | Bronze Bolt Heads | Cheap; sell the heads to an NPC.
11-20  | Iron Sheet | Watch guild iron prices. Keep sheets for later.
21-30  | Rod=bronze_rod | Uses 2 Iron Ingots, but Rods can be desynthed with lightning.
31-40  | Iron Mittens; ~Shinobi-Gatana | Mittens can be desynthed. Shinobi-gatana desynths to 43 (Jirokichi, Norg).
40-51  | Gorget | Make and desynth. Turn in the rank item first.
51-65  | Nodowa | Make and desynth; level before 60 and reach 61.
61-80  | ~Antican Pauldron; ~Durium Ingot; ~Tonberry Lantern | Antica also drop Darksteel Ore for rank items.
78-90  | ~Darksteel Nodowa; Molybdenum Ingot | Ingot caps 91. Molybdenum Ore is in the @lib shop.
90-96  | Relic Steel | Relic Iron from Dynamis, about 5-6 stacks.
96-110 | Wootz Ingot | Needs Rosewood Lumber; expensive. Celata-to-Cuirass needs Goldsmithing 60 as a sub.
''')
GUIDE['Goldsmithing'] = ('''Copper Hairpin, Brass Hairpin, Silver Hairpin, Chain Gorget, Mythril Ring, Mythril Gorget,
Mythril Breastplate, Torque, Colichemarde, Orichalcum Ring''', '''
1-10   | Brass Scales | Cheap and easy.
11-20  | Clear Topaz; Silver Sheet; ~Moblin Helm | Moblin Helm desynths are often cheap.
21-30  | Hiraishin | Make or buy the ingots.
31-40  | Mythril Ingot; Mythril Sheet; Electrum Ingot | Ingots cap 38, sheets 40. Keep some for later.
41-50  | ~Elemental Geode=flame_geode; Gold Ingot; ~Gold Orcmask | Geodes are in the @lib shop. Beastcoins drop in Dynamis.
50-62  | Platinum Ingot; Platinum Sheet; Gold Ring | Keep Platinum Ingots. Reach 62.
62-71  | Torque; Platinum Ring; ~Platinum Ring | Costly. Chrysoberyl-type rings or Conquest upgrades also work. Reach 71.
71-86  | Platinum Rod | Make and desynth for all it is worth.
74-90  | Orichalcum Ingot; Orichalcum Sheet | The other route. Aim for 85.
85-100 | Phrygian Sheet=phrygian_gold_sheet | The most expensive stretch.
100-110 | Phrygian Ring | Expensive; good luck.
''')
GUIDE['Clothcraft'] = ('''Cape, Cotton Cape, Heko Obi, Feather Collar, Wool Bracers, Red Cape, Wool Doublet,
Silk Cloak, Arhat's Hakama, Swith Cape''', '''
1-10   | Cotton Thread | Keep the thread for cloth.
10-20  | Cotton Hachimaki | Make and desynth. Reach 20.
20-30  | Wool Thread | Simple and cheap.
30-40  | Bird Fletchings; Hemp Gorget | Either works; the gorget can be desynthed.
40-50  | Silk Cloth | Make plenty: later rank items and steps use it.
50-60  | Green Ribbon | Make and desynth.
60-70  | Black Chocobo Fletchings=bag_of_blk._chocobo_fletchings; Gold Obi | Gold Obi can bridge to 67.
70-80  | Puk Fletchings | Puk wings are common.
80-90  | Giant Bird Fletchings | Plumes from Peryton, Valley of Sorrows.
90-98  | Wyrdweave | Wyrdstrands from King and Knight Crawlers, Crawler's Nest.
98-110 | Sparkstrand; Swith Cape | Very expensive; avoid a 1 level gap and use advanced support for the cape.
''')
GUIDE['Leathercraft'] = ('''Rabbit Mantle, Lizard Cesti, Dhalmel Mantle, Magic Belt, Cuir Bouilli, Raptor Jerkin,
Battle Boots, Tiger Gloves, Coeurl Mask, Panther Mask''', '''
1-10   | Solea; Lizard Strap | Lizard Skins are plentiful.
10-20  | Dhalmel Leather | Tea Leaves are usually cheaper than Willow Log.
20-30  | Parchment | Rolanberry from M&P's, Upper Jeuno.
30-40  | Waistbelt | Make and desynth.
40-50  | Raptor Mantle | Make and desynth.
50-60  | Tiger Leather | Tigers in Abyssea - La Theine.
60-70  | Coeurl Leather | Save HQ Coeurl Hides (Labyrinth of Onzozo). Reach 70.
70-82  | Peiste Leather; Coeurl Mantle | The mantle caps 85 and can be desynthed. Reach 82.
82-96  | Griffon Leather | Cheap Dynamis hides. Turn in at 88-90.
96-110 | Panther Mask | Also the last rank item. Caps 103; desynth them.
''')
GUIDE['Bonecraft'] = ('''Shell Ring, Bone Ring, Beetle Earring, Horn Ring, Carapace Gorget, Astragalos, Bone Patas,
Coral Hairpin, Coral Bangles, Hajduk Ring''', '''
1-10   | Cornette; Gelatin | Both easy.
10-20  | Carapace Powder; Beetle Ring | The ring needs level 10.
20-30  | Beetle Arrowheads | Caps 33.
30-40  | Horn Arrowheads; Carapace Mask | The mask can be desynthed.
40-50  | Scorpion Arrowheads | Claws from Girtabs, Quicksand Caves.
50-60  | Demon Arrowheads; Scorpion Mask; Ladybug Ring | The mask can be desynthed.
60-70  | Kilo Fan; Beast Horn | Beeswax is the hard part.
70-80  | Marid Ring; Saintly Ring; Eremite's Ring; Shofar | Shofar can be desynthed.
79-93  | Mammoth Tusk | Giant Frozen Heads from Dynamis - San d'Oria.
93-96  | Scorpion Helm; Dragon Ring; Wyvern Helm; Cerberus Ring | Reach at least 96.
96-110 | Chronos Tooth | Colossal Skulls from Dynamis - Windurst. The easiest 110.
''')
GUIDE['Alchemy'] = ('''Animal Glue, Poison Potion, Blinding Potion, Firesand, Fire Sword, Hi-Potion, Acid Kukri,
X-Potion, Bloody Sword, Pro-Ether''', '''
1-10   | Poison Dust | Yellow Globes from the Fishing guild. Keep the dust.
10-20  | Silent Oil; ~Tonberry Lantern; ~Goblin Mask | Desynth for Glass Fiber (and Olive Oil).
20-30  | ~Moblin Mask; Minnow; Artificial Lens; Eye Drops | Make and break Minnows.
30-36  | Vitriol; Carbon Fiber | Many Treant Bulbs. Stop at 36 and keep a Vitriol.
36-50  | Holy Water | Caps 51.
50-60  | Venom Dust; Glass Fiber; ~Monke-Onke | Keep the dust.
60-70  | Venom Potion; Holy Maul; Rainbow Powder; Paralysis Dust | Reach at least 66.
70-80  | Paralyze Potion; Bloody Bolt Heads | Reach 78.
78-93  | Icarus Wing; Marksman's Oil; Ouka Ranman | Ouka Ranman needs Woodworking 8.
84-99  | Cantarella | Fresh Orc Liver from Dynamis - San d'Oria.
96-110 | Pro-Ether | About 59 Ahriman Wings and 32 Wyvern Wings.
''')
GUIDE['Cooking'] = ('''Salmon Sub=salmon_sub_sandwich, Pea Soup, Vegetable Gruel, Meat Mithkabob, Apple Pie,
Yagudo Drink, Raisin Bread, Whitefish Stew, Seafood Stew, Magma Steak''', '''
1-10   | Sliced Sardine; Honey; Orange Juice; Pet Food Alpha Biscuit | Farm honey for later.
10-20  | Soy Milk; Baked Popoto; White Honey; Apple Juice; Pet Food Beta Biscuit | Stock a lot of White Honey.
20-30  | Iron Bread; Pineapple Juice; Pet Food Gamma Biscuit |
30-40  | Pie Dough; Melon Juice; Pet Food Delta Biscuit | Keep Pie Dough for a rank item.
40-50  | Orange au Lait; Batagreen Saute=batagreen_sautee; Grape Juice; Pet Food Epsilon Biscuit | Keep the Grape Juice.
50-60  | Stone Cheese; Yagudo Drink; Pet Food Zeta Biscuit |
60-70  | Red Curry Bun; Pear au Lait |
70-82  | Pamama au Lait; Chamomile Tea | Reach 82.
82-97  | Dawn Mulsum | Uses all the White Honey. Reach 97.
97-110 | Red Curry; Magma Steak | Gabbrath Meat is costly.
''')

def norm(s):
    return re.sub(r'[^a-z0-9]', '', s.lower())

names = {}
rows = re.findall(r"\((\d+),\d+,'((?:[^'\\]|\\.)*)','((?:[^'\\]|\\.)*)'", open(sys.argv[1], encoding='utf8', errors='replace').read())
for col in (1, 2):
    for r in rows:
        if r[1].startswith('???'):
            continue
        names.setdefault(norm(r[col].replace('\\', '')), int(r[0]))

missing = []
def lookup(entry):
    show, _, sql = entry.strip().partition('=')
    key = norm(sql or show)
    for k in (key, key[:-1] if key.endswith('s') else key + 's'):
        if k in names:
            return show, names[k]
    for prefix in ('pieceof', 'potionof', 'flaskof', 'vialof', 'pinchof', 'bottleof', 'plateof', 'bowlof', 'loafof',
                   'lumpof', 'spoolof', 'squareof', 'sheetof', 'jarof', 'servingof', 'slabof', 'sliceof', 'cupof',
                   'bagof', 'strandof', 'chunkof', 'handfulof', 'packof', 'setof', 'pairof', 'bunchof', 'clumpof',
                   'phialof', 'pieof', 'skeinof', 'ponzeof'):
        if prefix + key in names:
            return show, names[prefix + key]
    missing.append(entry)
    return show, 0

def lua(s):
    return "'" + s.replace('\\', '\\\\').replace("'", "\\'") + "'"

crafts = ['Woodworking', 'Smithing', 'Goldsmithing', 'Clothcraft', 'Leathercraft', 'Bonecraft', 'Alchemy', 'Cooking']
out = ['-- Generated by tools/make_guide.py from the Valhalla forum guide "Crafting all to 110". Do not edit.',
       'return {']
for craft in crafts:
    items, path = GUIDE[craft]
    items = [lookup(x) for x in items.split(',')]
    assert len(items) == 10, craft
    out.append('    { -- ' + craft)
    out.append('        items = {')
    out += ['            { %s, %d },' % (lua(n), i) for n, i in items]
    out.append('        },')
    out.append('        path = {')
    for line in path.strip().splitlines():
        span, recipes, tip = [x.strip() for x in line.split('|')]
        lo, hi = span.split('-')
        made = []
        for r in recipes.split(';'):
            r = r.strip()
            n, i = lookup(r.lstrip('~'))
            made.append('{ %s, %d%s }' % (lua(n), i, ', true' if r.startswith('~') else ''))
        out.append('            { %s, %s, { %s }, %s },' % (lo, hi, ', '.join(made), lua(tip)))
    out.append('        },')
    out.append('    },')
out.append('}')
here = os.path.dirname(os.path.abspath(__file__))
open(os.path.join(here, '..', 'addons', 'valsynth', 'lib', 'guide.lua'), 'w', newline='\r\n').write('\n'.join(out) + '\n')
print('not found:', missing)
