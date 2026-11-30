"""Bake original polygon cutouts to compact, headerless RGBA (ImageMagick)."""
import subprocess
from pathlib import Path
from html import escape
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parent
shapes = []
def poly(color, points):
    shapes.append(f'<polygon fill="#{color}" points="{points}"/>')
def line(color, points, width=1):
    shapes.append(f'<polyline fill="none" stroke="#{color}" stroke-width="{width}" points="{points}"/>')
def rect(color,x,y,w,h):
    shapes.append(f'<rect fill="#{color}" x="{x}" y="{y}" width="{w}" height="{h}"/>')
def oval(color,x,y,rx,ry):
    shapes.append(f'<ellipse fill="#{color}" cx="{x}" cy="{y}" rx="{rx}" ry="{ry}"/>')
def bake(name,w=48,h=64):
    with TemporaryDirectory() as tmp:
        p=Path(tmp)/'art.svg'
        p.write_text(f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}">'+''.join(shapes)+'</svg>')
        subprocess.run(['rsvg-convert',str(p),'-o',str(p.with_suffix('.png'))],check=True)
        subprocess.run(['magick',str(p.with_suffix('.png')),'-depth','8','RGBA:'+str(root/(name+'.rgba'))],check=True)
    shapes.clear()
def objective_assets():
    # Brass reliquary with a visible rune and broken chain.
    poly('342932','7,47 9,33 16,28 18,24 30,24 34,28 40,33 42,47 39,54 9,54')
    poly('ddaa63','9,41 11,34 18,30 30,30 38,34 39,41')
    rect('876046',9,41,30,10)
    rect('d0a064',12,48,24,2)
    rect('3a2532',20,39,8,11)
    rect('f7d098',23,40,2,7)
    rect('f7d098',21,43,6,2)
    line('aa7660','17,24 10,20 8,15 13,13',2)
    bake('relic')
    # Cyan ward lantern, with a handle and luminous glass between the braces.
    line('9bd0bd','19,18 18,11 24,6 30,11 29,18',2.5)
    poly('533948','12,25 16,17 32,17 36,25 39,50 33,57 15,57 9,50')
    poly('8fecda','16,26 32,26 34,47 14,47')
    poly('e0ffe0','20,41 19,31 25,27 29,39 25,46 21,46')
    line('617b72','19,25 18,49 30,49 29,25',2)
    rect('9bd0bd',12,49,24,3)
    bake('relay_lantern')

objective_assets()

# The parts of a pose are redrawn around shared joints. All grounded poses plant
# at least one foot at y=62. Ready, strike and recovery have separate silhouettes.
def animation_assets(kinds=('cantor', 'wolf', 'marrow', 'veil', 'zombie')):
    footfalls = [(0, 0), (4, 0), (0, 0), (0, 4)]
    for kind in kinds:
        poses = ['idle', 'step1', 'step2', 'step3', 'step4', 'strike', 'recover']
        if kind in ('wolf', 'zombie'):
            poses.append('ready')
        for pose in poses:
            step = int(pose[-1])-1 if pose.startswith('step') else -1
            reach = {'strike': 1.0, 'ready': 0.58, 'recover': 0.38}.get(pose, 0.0)
            dx = [3, 1, -3, -1][step] if step >= 0 else 0
            lift_left, lift_right = footfalls[step] if step >= 0 else (0, 0)
            squat = 6 if pose == 'ready' else (2 if pose == 'recover' else 0)

            def limb(points, dark, lit, width):
                path = ' '.join(f'{x},{y}' for x,y in points)
                line(dark, path, width+2)
                line(lit, path, width)

            if kind == 'wolf':
                # The haunches lead the stride; the foreclaws sweep forward on impact.
                limb([(20,39+squat),(13-dx,49),(7+dx,61-lift_left)],'241c28','68444a',6)
                limb([(26,41+squat),(32+dx,51),(37-dx,61-lift_right)],'241c28','8a5953',6)
                poly('342534',f'9,{29+squat} 14,{18+squat} 32,{19+squat} 38,{30+squat} 26,{45+squat} 15,{44+squat}')
                poly('73515b',f'13,{28+squat} 19,{19+squat} 34,{24+squat} 29,{35+squat} 20,{40+squat}')
                hy = 7+squat
                poly('211c28',f'13,{hy+11} 14,{hy-4} 23,{hy+4} 31,{hy-5} 35,{hy+5} 45,{hy+10} 40,{hy+18} 25,{hy+19} 16,{hy+15}')
                poly('ad7c6d',f'18,{hy+1} 24,{hy+8} 31,{hy} 32,{hy+9} 43,{hy+11} 37,{hy+14} 26,{hy+12} 22,{hy+17}')
                rect('f8bb62',27,hy+8,4,2)
                line('723341',f'31,{hy+16} 42,{hy+14}',2)
                for x in (34, 39):
                    poly('e9c4a0',f'{x},{hy+15} {x+2},{hy+14} {x},{hy+19}')
                for side in (-1, 1):
                    shoulder_x = 24 + side*10
                    claw_x = int(24 + side*(16 + reach*4) - dx*side)
                    claw_y = int(44+squat - (22 if pose == 'strike' else 12)*reach + dx*side)
                    limb([(shoulder_x,24+squat),(shoulder_x+side*3,35+squat),(claw_x,claw_y)],'251e29','9a6b64',5)
                    for offset in (0, 2, 4):
                        line('f2d0ae',f'{claw_x-side*offset},{claw_y} {claw_x+side*(2-offset)},{claw_y+(4 if reach<0.5 else -5)}',1.25)
            elif kind == 'cantor':
                limb([(21,41),(16-dx,53),(14+dx,61-lift_left)],'1e1523','4d3347',6)
                limb([(27,41),(31+dx,53),(34-dx,61-lift_right)],'1e1523','6b3b4d',6)
                swing = dx * 2
                poly('231727',f'6,{52+swing} 12,25 15,17 23,20 34,15 38,28 43,{53-swing} 29,49 30,56 19,52 13,58')
                poly('7e334c',f'8,{49+swing} 15,24 21,22 20,40 16,{54+swing}')
                poly('ab4856','18,24 24,20 31,24 28,40 22,49 19,38')
                line('e2ac70','17,24 24,35 32,23',1.6)
                rect('d3a164',23,35,2,7)
                for side in (-1, 1):
                    end_x = int(24+side*(14+reach*5))
                    end_y = int(39+dx*side-reach*15)
                    limb([(24+side*9,24),(24+side*12,34),(end_x,end_y)],'332035','793d56',5)
                    oval('d7aea9',end_x,end_y,2.5,3)
                yy = 2 if pose == 'strike' else 0
                poly('34253a',f'16,{13+yy} 17,{5+yy} 23,{2+yy} 30,{3+yy} 33,{9+yy} 32,{15+yy} 26,{20+yy} 20,{18+yy}')
                poly('c6a8a7',f'17,{12+yy} 21,{7+yy} 24,{10+yy} 29,{7+yy} 32,{12+yy} 28,{19+yy} 23,{21+yy} 18,{17+yy}')
                line('843345',f'19,{13+yy} 22,{14+yy} 26,{14+yy} 30,{12+yy}')
                if reach > 0.2:
                    poly('fff0ce',f'21,{16+yy} 23,{17+yy} 22,{22+yy} 26,{16+yy} 28,{16+yy} 27,{22+yy}')
            elif kind == 'marrow':
                bone, shade = 'dac9a2','53424c'
                limb([(20,35),(14-dx,48),(11+dx,61-lift_left)],shade,bone,2)
                limb([(27,35),(33+dx,48),(37-dx,61-lift_right)],shade,bone,2)
                line(bone,'23,14 24,34',3)
                for y in (19,22,25,28):
                    line(bone,f'15,{y} 18,{y+4} 24,{y+5} 30,{y+2} 32,{y-1}',1.5)
                poly('ac937e','16,33 23,32 31,33 29,38 23,36 19,39')
                poly(bone,'17,6 21,2 29,3 32,7 30,14 27,16 26,19 21,18 19,14 16,12')
                rect('302636',18,8,4,4); rect('302636',26,8,4,4)
                rect('efaf60',19,9,2,1); rect('efaf60',27,9,2,1)
                bow_y = int(31-8*reach+dx)
                hand_x = int(18-7*reach)
                limb([(17,20),(12,30),(hand_x,bow_y+1)],shade,bone,2)
                limb([(30,20),(33,29),(39,bow_y)],shade,bone,2)
                line('a3694d',f'35,{bow_y-16} 42,{bow_y-8} 43,{bow_y+5} 38,{bow_y+13} 34,{bow_y+16}',2.5)
                line('dbc5a3',f'35,{bow_y-16} {33 if pose == "strike" else 30},{bow_y} 34,{bow_y+16}')
                if pose == 'strike':
                    line('efd081',f'{hand_x},{bow_y} 46,{bow_y}',1)
                    poly('e2be75',f'42,{bow_y-2} 47,{bow_y} 42,{bow_y+2}')
            elif kind == 'zombie':
                # One foot drags and the other takes the weight as the body lists.
                lean = [1, 3, -2, -1][step] if step >= 0 else (4 if pose == 'strike' else 0)
                slump = 3 if pose == 'ready' else (1 if step in (1, 3) else 0)
                shoulder = 24 + lean
                limb([(20,38),(16-dx,50),(12+dx,61-lift_left)],'20212a','484954',6)
                limb([(27,39),(29+dx,50),(34-dx,61)],'232329','64606a',6)
                rect('382d30',8+dx,60-lift_left,8,3)
                rect('3f3436',31-dx,60,8,3)
                poly('222332',f'12,{23+slump} {shoulder-5},{18+slump} {shoulder+7},{19+slump} 35,26 33,35 33,44 26,41 22,46 19,41 13,43')
                poly('565d67',f'13,{25+slump} {shoulder-3},{20+slump} {shoulder+4},{23+slump} 21,35 20,40 14,42')
                poly('77736b',f'{shoulder+1},{22+slump} {shoulder+8},{23+slump} 33,29 27,33 24,36 22,31')
                line('363640',f'{shoulder-5},{23+slump} 21,34 20,42',1.2)
                line('988479',f'{shoulder+4},{25+slump} {shoulder+7},{26+slump} 27,30',1.4)
                for side in (-1, 1):
                    x = int(shoulder+side*(13+reach*4)) if side < 0 else int(shoulder+side*(13+reach*3))
                    y = int(43-25*reach + dx*side + (2 if side > 0 else 0))
                    limb([(shoulder+side*8,25+slump),(shoulder+side*11,34-8*reach),(x,y)],'25242c','454c53',5)
                    oval('777b5b',x,y,2.4,3.4)
                    line('a9a77c',f'{x-1},{y} {x-1},{y+3}',1)
                skull = shoulder+1
                face_y = 7 + slump
                poly('303230',f'{skull-7},{face_y+3} {skull-4},{face_y-2} {skull+4},{face_y-3} {skull+8},{face_y+2} {skull+8},{face_y+9} {skull+4},{face_y+15} {skull-4},{face_y+14} {skull-7},{face_y+11}')
                poly('8b8c64',f'{skull-5},{face_y+5} {skull-1},{face_y} {skull+5},{face_y+1} {skull+7},{face_y+6} {skull+4},{face_y+13} {skull-3},{face_y+12} {skull-5},{face_y+10}')
                poly('b3ac82',f'{skull-4},{face_y+5} {skull-1},{face_y+1} {skull+4},{face_y+2} {skull+1},{face_y+5} {skull-2},{face_y+8}')
                rect('30332b',skull-4,face_y+6,3,2)
                rect('30332b',skull+2,face_y+5,3,2)
                rect('be9a66',skull-3,face_y+6,1,1)
                rect('d1b17e',skull+3,face_y+5,1,1)
                poly('40302c',f'{skull-4},{face_y+9} {skull+3},{face_y+9} {skull+5},{face_y+11} {skull+2},{face_y+13} {skull-2},{face_y+12}')
                rect('a39b77',skull-1,face_y+9,2,1)
                line('655851',f'{skull+4},{face_y+6} {skull+2},{face_y+8} {skull+5},{face_y+9}',0.85)
            else:
                tail = dx * 2
                reach_x = int(reach*5)
                poly('304450',f'{4-reach_x},{45-int(reach*13)} 12,26 12,16 18,8 23,2 30,5 35,15 36,27 {43+reach_x},{42-int(reach*13)} {40+tail},49 {34+tail},47 {37+tail},56 {27+tail},51 {25+tail},63 {19+tail},53 {10+tail},59 13,46')
                poly('61999f',f'7,43 15,25 15,16 23,6 29,7 33,17 28,15 21,19 18,32 {13+tail},43')
                poly('bad7cc','15,21 20,10 25,7 29,11 24,10 20,16')
                poly('151f32','18,24 21,16 27,12 31,17 28,24 23,28')
                rect('d1ffe8',21,19,2,2); rect('d1ffe8',27,18,2,2)
                line('86b6b2',f'31,26 32,35 {37+tail},45',2)
                line('79aeb0',f'23,33 25,44 {20+tail},54',2)
                if reach > 0.2:
                    poly('88bcbf',f'15,25 8,21 {3-reach_x},{16-int(reach*8)} 1,27 7,33 14,32')
                    poly('a8d0cd',f'31,25 39,17 {43+reach_x},{16-int(reach*8)} 46,26 40,33 34,31')
                    poly('181e30','22,24 28,22 26,33')
            bake(kind if pose == 'idle' else f'{kind}_{pose}')

def architecture_assets():
    rect('292634',0,0,64,96)
    for y in range(0,96,12):
        shift = 9 if y % 24 else 0
        for x in range(-shift,64,18):
            v = (x*13+y*7)%14
            color = f'{113+v:02x}{100+v:02x}{111+v:02x}'
            rect(color,x+1,y+1,16,10)
            line('9c9099',f'{x+2},{y+1} {x+16},{y+1}')
            line('564955',f'{x+3},{y+10} {x+17},{y+10}')
    for x in (0,1,60,61):
        rect('8f828c',x,0,1,96)
    bake('facade_stone',64,96)

    rect('413039',0,0,64,96)
    for y in range(0,96,8):
        rect('88736d',0,y+1,64,6)
        line('a68a7b',f'0,{y+1} 64,{y+1}')
        x = (y*7)%58
        line('726061',f'{x},{y+4} {x+8},{y+3} {x+14},{y+5}')
    for x in (0, 58):
        rect('3d2933',x,0,6,96)
        rect('725647',x+1,0,2,96)
    line('45303a','3,91 60,49 3,4',4)
    bake('facade_timber',64,96)

    rect('343243',0,0,64,96)
    for y in range(0,96,12):
        rect('756775',0,y,64,8)
        line('a19398',f'0,{y} 64,{y}',2)
        for x in range(y%24,64,16):
            line('463e52',f'{x},{y} {x},{y+8}')
    bake('coping',64,96)

    # The pipe organ sits on a carved plinth, with bronze pipes behind keys.
    poly('2c202d','2,63 3,25 8,25 8,13 17,13 17,7 22,7 24,1 27,7 32,7 32,13 40,13 40,25 45,25 47,63')
    for x in range(7,43,4):
        peak = int(7+abs(x-23)*0.75)
        rect('b48c63',x,peak,2,39-peak)
        rect('edd2a1',x,peak+2,1,36-peak)
    rect('704653',4,42,40,19)
    rect('a87057',6,44,36,4)
    rect('d4bc9b',10,46,28,3)
    for x in range(11,38,3): rect('342931',x,46,1,3)
    rect('4b2d38',4,59,40,4)
    bake('organ')

    poly('49363d','4,62 4,23 1,23 1,18 15,14 15,3 34,3 34,15 46,18 46,23 44,23 44,62')
    for y in (6,12,25,33,41,49,57):
        line('9b7164',f'5,{y} 43,{y}',1)
    rect('b08567',1,18,46,4)
    poly('1f1926','11,58 11,36 17,30 30,30 37,36 37,58')
    oval('733847',24,55,12,4)
    poly('de693f','13,56 17,48 19,52 23,39 30,50 33,45 35,55')
    poly('f6bc68','19,56 23,48 27,52 29,48 31,55')
    rect('62515b',2,59,44,4)
    bake('fireplace')

    poly('333343','1,62 1,59 5,57 5,23 2,23 24,6 46,23 43,23 43,56 47,60 47,63')
    poly('92868c','3,22 24,8 45,22 41,23 24,13 8,24')
    rect('746d78',6,24,36,32)
    poly('232638','13,57 13,35 17,29 24,25 31,29 35,35 35,57')
    rect('555565',15,41,18,15)
    line('8f8384','24,32 24,49',2); line('8f8384','20,37 28,37',2)
    line('b2a098','5,57 43,57',2); line('b2a098','3,61 45,61',2)
    bake('mausoleum')

    rect('70524d',22,6,4,56); rect('986c56',22,8,1,52)
    poly('986b59','6,16 37,12 43,16 38,21 6,25 2,21')
    poly('604854','14,32 41,30 45,35 12,41 4,37')
    line('d0ab78','12,19 34,16'); line('b28e75','15,36 33,33')
    bake('signpost')

    poly('403948','4,63 8,40 14,36 14,24 10,23 23,9 37,22 32,26 32,36 40,41 44,63')
    poly('a18779','10,22 23,9 37,22 32,23 23,15 14,24')
    rect('302736',17,25,13,17)
    rect('f5c36e',22,29,3,9)
    line('8f7b75','6,58 41,58',2)
    bake('shrine')

    poly('634f57','4,62 4,30 10,23 10,14 38,14 38,24 44,31 44,62')
    rect('302b3a',8,27,32,29)
    for y in (33,43,52):
        for x in (14,24,34):
            oval('c5aa8b',x,y,3,3)
            rect('4a3c49',x-2,y-1,4,2)
    rect('94796c',3,57,42,4)
    bake('ossuary')

    poly('463039','7,24 32,20 43,27 40,34 29,36 27,56 36,59 36,62 11,62 11,58 21,55 20,36 9,33')
    poly('a88367','8,24 32,20 40,25 28,31 12,31')
    poly('6e3b4c','12,25 29,21 34,25 20,30 15,28')
    line('dbb284','14,25 28,23',1)
    bake('lectern')

    poly('50485b','3,35 12,30 38,30 45,35 44,45 39,46 39,59 43,60 43,63 5,63 5,59 9,59 9,46 3,45')
    rect('b0a0a1',3,35,42,4)
    poly('842f47','17,37 31,37 32,55 25,61 17,55')
    line('ddad75','24,40 24,53',2); line('ddad75','21,44 28,44')
    for x in (12,35):
        rect('cead83',x,25,2,7); oval('f9c672',x+1,23,1.3,2.6)
    bake('altar')

    poly('423d4a','4,59 4,43 13,36 35,36 44,43 44,59 35,63 13,63')
    oval('a89a94',24,43,20,7); oval('292838',24,43,15,4)
    for x in (10,36): rect('876757',x,17,3,27)
    poly('6f4950','4,20 21,8 28,8 44,20 41,24 7,24')
    line('a77662','6,20 42,20',2)
    line('a79d83','24,23 24,43',1)
    bake('well')

if __name__ == '__main__':
    import sys
    if '--architecture' in sys.argv:
        animation_assets()
        architecture_assets()
        sys.exit()

animation_assets()
architecture_assets()

# Grave monument.
poly('363444','6,61 8,56 11,54 11,25 7,22 9,17 16,16 17,10 24,4 31,10 32,16 39,17 40,23 36,26 36,54 40,55 43,61')
poly('888083','10,20 18,18 19,11 24,7 29,12 29,18 37,20 35,23 12,23')
rect('696474',14,25,18,28);rect('403f52',17,28,12,19);line('959090','23,31 23,44',2);line('959090','19,35 27,35',2)
line('afa099','10,56 36,56');bake('grave')
# Four bells share the same cast-bronze body, weathered rim and iron yoke.
poly('2a202b','8,9 16,9 19,6 29,6 32,9 40,9 40,14 32,14 31,20 17,20 15,14 8,14')
poly('8d6759','9,9 38,9 38,11 9,11');oval('b19275',24,9,2,2)
poly('2c2028','12,44 14,26 18,19 24,16 30,18 34,25 36,41 42,48 43,54 37,58 11,58 5,54 6,49')
poly('855443','13,44 16,26 19,21 25,18 30,21 33,27 34,42 39,49 9,50')
poly('ca9460','14,43 17,26 21,20 25,19 22,28 21,39 17,49 10,50')
poly('684141','27,20 30,22 32,29 34,42 39,49 29,48 27,41 28,31')
line('56343c','17,28 24,26 30,28');line('b07b55','15,40 24,38 34,40')
line('d4a060','10,49 20,46 29,46 39,49',1.5)
poly('4a3137','7,52 13,50 33,50 41,52 40,55 34,57 13,57 8,55')
line('bf8d58','9,52 19,51 31,51 40,52');oval('2b2029',24,55,13,2)
oval('5c3c3a',24,57,3.6,3.1);oval('dbaa6d',23,58,1.5,1.4)
line('e7b985','21,23 18,29 18,32')
bake('bell')

for name,c,d in [('heart','ff895e','912c43'),('ward','a9efdf','3c8589')]:
    line(d,'24,15 40,32 24,50 8,32 24,15');line(c,'24,12 27,16 24,20 21,16 24,12')
    if name=='heart':
        poly(d,'13,28 16,23 22,24 24,27 29,23 34,25 35,31 24,43 13,33')
        poly(c,'14,29 17,25 21,26 17,29 17,33')
    else:
        poly(d,'24,22 34,26 31,36 24,42 17,36 14,26')
        line(c,'18,28 24,24 29,27 24,37 24,28',2)
    bake(name)
# Cartridge boxes with a color band and tally marks for the weapon slot.
for slot, strap in enumerate(('c8aa6c', 'a1bd99', 'bf7973', 'a28bae')):
    poly('34282f','3,51 10,44 37,44 44,51 44,62 3,62')
    poly('846456','5,51 11,45 35,45 42,51 42,60 5,60')
    poly('ac8767','5,51 12,45 35,45 42,51')
    rect('634c4b',6,54,35,5)
    rect(strap,14,45,19,4);rect(strap,14,52,19,8)
    for mark in range(slot+1):
        rect('3a2931',17+mark*4,54,2,4)
    bake(f'ammo{slot}')
# Each weapon is a faceted viewmodel with its own receiver, ribs and front sight.
for n in range(4):
    poly('211b27','16,80 25,59 45,47 72,48 96,69 106,80')
    poly('775158','22,80 28,63 44,52 54,55 44,68 37,80')
    poly('aa7970','31,63 43,54 49,55 43,60 36,62 29,72')
    poly('3c3541','67,52 76,54 97,72 102,80 82,80 64,64')
    width=[7,9,10,17][n]
    for j in ([ -8,8 ] if n==3 else [0]):
        w=7 if n==3 else width
        x=60+j; y=[26,18,9,15][n]
        poly('1e1d2b',f'{x-w},{y+2} {x-2},{y-3} {x+w},{y} {x+w+4},51 {x+w+6},65 {x+1},74 {x-w-6},62')
        poly('a7a1a1',f'{x-w},{y+2} {x-2},{y-2} {x+w},{y} {x+w+2},45 {x-2},48 {x-w-3},45')
        poly('636476',f'{x-2},{y+2} {x+w-2},{y+1} {x+w+2},47 {x-2},50')
        poly('3f3c4d',f'{x-w},{y+4} {x-w+3},{y+3} {x-w+1},46 {x-w-3},48')
        rect('e5c782',x-1,y-4,3,4)
        for k in range(4):
            yy=44+k*4
            line('78544e' if n>=2 else '373544',f'{x-w-3},{yy} {x-1},{yy+4} {x+w+3},{yy+1}',3)
        line('cbb081',f'{x-w-3},60 {x-1},64 {x+w+3},60')
    if n==1:
        poly('6e6468','46,41 52,36 68,36 76,42 74,54 64,59 49,54');line('c59e77','48,43 55,40 69,41',2)
    bake('gun'+str(n),120,80)
import random
random.seed(31)
# A repeat is one bay of masonry, with hand-drawn tracery and chipped blocks.
for index,name in enumerate(['abbey','yard','crypt','pillar','coffin']):
    base=[(102,78,87),(83,79,96),(69,86,92),(112,88,96),(88,94,101)][index]
    stone=lambda v: ''.join(f'{max(0,min(255,b+v)):02x}' for b in base)
    rect(stone(-32),0,0,64,96)
    for y in range(0,96,8):
        for x in range(-16 if y%16 else 0,64,16):
            v=random.randint(-12,12)
            rect(stone(v),x+1,y+1,15,7)
            line(stone(v+13),f'{x+2},{y+1} {x+14},{y+1}')
            for _ in range(5):
                rect(stone(v+random.randint(-11,11)),x+random.randrange(1,16),y+random.randrange(2,7),2,1)
    if index==0:
        poly('302837','7,66 7,33 11,22 20,13 32,4 44,13 53,22 57,33 57,66')
        poly('b09b98','10,63 10,33 16,22 32,8 48,22 54,33 54,63')
        poly('402940','13,61 13,34 19,23 32,12 45,23 51,34 51,61')
        for x in range(14,51,4):
            top=16+abs(32-x)*1.03
            for y in range(18,60,5):
                if y>top: rect(random.choice(['944454','b45550','cd7856','74425a','dd9871','85506a']),x,y,3,4)
        for x in [24,39]:line('38303c',f'{x},60 {x},34 32,24',2)
        line('f3bf8a','32,32 39,40 32,50 25,40 32,32')
        rect('a99a99',6,65,52,3);rect('514151',9,68,46,2)
    elif index==2:
        for x in [6,35]:
            for y in [16,55]:
                poly('292c3b',f'{x},{y+24} {x},{y+9} {x+5},{y+2} {x+12},{y} {x+20},{y+5} {x+22},{y+11} {x+22},{y+24}')
                for j in range(3):
                    xx=x+5+j*6
                    oval('a09d8e',xx,y+18,3.5,4)
                    rect('34343e',xx-2,y+17,2,2);rect('34343e',xx+1,y+17,2,2)
                rect('91a09c',x-1,y+25,25,2)
    elif index>=3:
        for x in range(4,63,10):
            rect(stone(-18),x,8,3,80);rect(stone(+19),x+3,8,2,80)
        for y in [4,11,74,84,91]:rect(stone(25),0,y,64,2)
    else:
        for j in range(19):
            x=random.randrange(64); y=random.randrange(20,80)
            line('515749',f'{x},{y} {x+2},{y+5} {x-1},{y+12}')
    bake(name,64,96)
# Compact monospace HUD atlas; the display wordmark is separately typeset.
# Five-bit rows for a custom seven-pixel high engraved HUD alphabet.
glyphs = {
'A':[14,17,17,31,17,17,17], 'B':[30,17,17,30,17,17,30],
'C':[15,16,16,16,16,16,15], 'D':[30,17,17,17,17,17,30],
'E':[31,16,16,30,16,16,31], 'F':[31,16,16,30,16,16,16],
'G':[15,16,16,23,17,17,15], 'H':[17,17,17,31,17,17,17],
'I':[14,4,4,4,4,4,14], 'J':[7,2,2,2,2,18,12],
'K':[17,18,20,24,20,18,17], 'L':[16,16,16,16,16,16,31],
'M':[17,27,21,21,17,17,17], 'N':[17,25,25,21,19,19,17],
'O':[14,17,17,17,17,17,14], 'P':[30,17,17,30,16,16,16],
'Q':[14,17,17,17,21,18,13], 'R':[30,17,17,30,20,18,17],
'S':[15,16,16,14,1,1,30], 'T':[31,4,4,4,4,4,4],
'U':[17,17,17,17,17,17,14], 'V':[17,17,17,17,10,10,4],
'W':[17,17,17,21,21,27,17], 'X':[17,17,10,4,10,17,17],
'Y':[17,17,10,4,4,4,4], 'Z':[31,1,2,4,8,16,31],
'0':[14,17,19,21,25,17,14], '1':[4,12,4,4,4,4,14],
'2':[14,17,1,2,4,8,31], '3':[30,1,1,14,1,1,30],
'4':[2,6,10,18,31,2,2], '5':[31,16,30,1,1,17,14],
'6':[14,16,16,30,17,17,14], '7':[31,1,2,4,8,8,8],
'8':[14,17,17,14,17,17,14], '9':[14,17,17,15,1,1,14],
'/':[1,1,2,4,8,16,16],"'":[4,4,8],'.':[0,0,0,0,0,0,4],':':[0,4,4,0,4,4,0],
'%':[25,26,4,4,11,19,0],
'[':[14,8,8,8,8,8,14],']':[14,2,2,2,2,2,14],
'-':[0,0,0,14],'+':[0,4,4,31,4,4]}
for i in range(32,127):
    x=(i-32)%16*8;y=(i-32)//16*13
    for j,row in enumerate(glyphs.get(chr(i).upper(),[])):
        for k in range(5):
            if row & (16>>k): rect('ffffff',x+k,y+j+3,1,1)
bake('letters',128,78)
shapes.append('<text x="160" y="48" text-anchor="middle" fill="#f3d8ae" font-family="Georgia" font-size="48" letter-spacing="-1">The Final Toll</text>')
bake('wordmark',320,58)
for j in range(45):
    x=random.randint(4,44);y=random.randint(49,59)
    oval(random.choice(['592036','832636','9e3541','4b2234']),x,y,random.randint(1,5),random.randint(1,3))
for x,y in [(12,49),(19,54),(35,48),(25,50),(27,57)]:
    poly('a04548',f'{x-4},{y} {x},{y-6} {x+5},{y-3} {x+6},{y+2} {x+1},{y+4}')
    line('c87865',f'{x-1},{y-3} {x+2},{y-4} {x+4},{y-2}')
line('ddbc9a','11,54 16,52 20,53',2)
bake('remains')
for x,y in [(16,33),(23,22),(30,36)]:
    rect('927a67',x-2,y,5,59-y);rect('dfbd8b',x-2,y,2,56-y)
    poly('ea8747',f'{x-3},{y-2} {x+1},{y-12} {x+3},{y-4} {x+1},{y}')
    rect('fff3ae',x,y-5,2,4)
bake('candles')
# Painted cylindrical horizon, seen beyond the collapsed nave and grave wall.
import math
for y in range(126):
    v=y//4
    rect(f'{44+v:02x}{29+v//2:02x}{57+v:02x}',0,y,1024,1)
sky_gradient = shapes.copy()
for _ in range(250):
    x=random.randrange(1024);y=random.randrange(95)
    rect(random.choice(['8c7889','b69d9e','695a72']),x,y,1,1)
oval('8c6275',296,43,25,25);oval('dcac98',296,43,23,23)
for _ in range(37):
    x,y=random.randint(-19,19),random.randint(-19,19)
    if x*x+y*y<328: oval('c79790',296+x,43+y,random.randint(1,3),1)
night_sky_length = len(shapes)
for _ in range(85):
    x=random.randrange(1024);y=random.randrange(17,90);w=random.randint(10,63)
    poly(random.choice(['534055','594258','63485b']),f'{x},{y} {x+w//2},{y-2} {x+w},{y+1} {x+w//3},{y+2}')
for layer,color in [(0,'4b3c52'),(1,'382f43')]:
    pts=' '.join(f'{x},{int(79+layer*12+8*math.sin(x/49+layer)+4*math.sin(x/13))}' for x in range(0,1025,4))
    poly(color,pts+' 1024,126 0,126')
for x,y in [(66,65),(110,76),(357,70),(638,67),(680,73),(843,75)]:
    rect('302b40',x,y,13,40);poly('302b40',f'{x-3},{y} {x+6},{y-28} {x+16},{y}')
    rect('ab7766',x+5,y+5,2,5)
for i in range(156):
    x=random.randrange(1024);y=random.randint(76,109)
    poly('2a2639',f'{x},{y-12} {x+5},{y+1} {x+3},{y+1} {x+8},{y+12} {x+2},{y+12} {x+3},126 {x-2},126 {x-1},{y+12} {x-8},{y+12} {x-4},{y} ')
day_sky = sky_gradient + shapes[night_sky_length:]
bake('horizon',1024,126)
shapes.extend(day_sky)
bake('horizon_day',1024,126)

# Two nested starbursts expose the barrel for a few frames after each discharge.
poly('e0713f','25,2 28,18 35,10 32,23 46,18 36,28 47,31 32,34 36,45 26,38 24,48 20,36 10,43 14,32 2,34 14,26 4,18 20,22')
poly('ffd784','24,12 27,23 33,19 30,26 39,28 30,30 31,36 25,33 22,41 21,32 13,34 18,28 12,24 22,26')
oval('fff3bd',24,29,4,6)
bake('flare',48,50)

# Brass oil reservoir, glass chimney and iron carrying bail.
line('7d695d','15,31 12,18 16,9 23,5 31,9 35,18 32,30',2)
poly('57404a','14,45 17,38 16,24 20,16 28,16 32,24 31,39 35,46 32,52 16,52')
poly('e1a45c','18,36 19,23 22,18 27,18 30,25 29,37')
poly('fff3ac','20,35 22,29 24,22 25,28 28,33 26,38 22,38')
rect('473342',15,39,18,3)
oval('a2794f',24,48,10,5)
rect('685259',21,52,6,8)
oval('88715c',24,61,11,2)
bake('lamp')

# A lightning-split pollard, with crooked limbs visible against the sky.
poly('3a303a','9,63 18,52 22,33 19,18 24,9 26,29 30,21 29,38 26,56 34,63')
for points in ['23,37 15,29 12,18 6,14','21,29 10,25 5,18','26,32 37,22 39,11 44,6','24,20 31,11 32,4','18,53 23,41 23,33']:
    line('594651',points,3)
line('927364','20,55 24,40 23,33',1)
bake('snag')

# Shuttered street front, timber-panelled house, and ivy-covered garden stone.
for name,wall,joint in [('shutter','856e73','4f4451'),('timber','896655','463842'),('ivy','626f65','39484b')]:
    rect(wall,0,0,64,96)
    for y in range(0,96,8):
        rect(joint,0,y,64,1)
        for x in range((y//8%2)*10,64,20): rect(joint,x,y,1,8)
    if name=='shutter':
        for x in [7,35]:
            rect('b79b88',x-2,13,22,38);rect('362e39',x,15,18,34)
            for y in range(17,47,4): rect('69565a',x+1,y,16,2)
            rect('97806d',x+8,15,2,33)
    elif name=='timber':
        for x in [2,57]: rect('452f33',x,0,5,96)
        line('594042','5,6 58,64',4);rect('62494a',0,64,64,5)
    else:
        for x in range(0,64,7):
            line('303d3b',f'{x},0 {x+4},12 {x-2},32',2)
            for y in range(4,31,7): oval('53614c',x+(y%6),y,4,2)
    bake(name,64,96)
