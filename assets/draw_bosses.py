"""Bake the original boss cutouts at the game's native sprite resolution."""
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

W, H = 112, 88


def polygon(color, points):
    return f'<polygon fill="#{color}" points="{points}"/>'


def line(color, points, width):
    return (f'<polyline fill="none" stroke="#{color}" stroke-width="{width}" '
            f'stroke-linejoin="round" stroke-linecap="square" points="{points}"/>')


def oval(color, x, y, rx, ry):
    return f'<ellipse fill="#{color}" cx="{x}" cy="{y}" rx="{rx}" ry="{ry}"/>'


def limb(points, shade, edge, width):
    return line('19141b', points, width + 4) + line(shade, points, width) + line(edge, points, width * 0.24)


def moose(sway, lean, fury):
    ink, bone, stain = '23191c', 'bda78d', '6d3337'
    art = oval('17151e', 56, 83, 39, 4)
    for x, side in ((33, -1), (77, 1)):
        foot = x + sway * side
        art += limb(f'{x},54 {x-side*3},67 {foot},{82-abs(sway)*max(0,side)}', '523a39', '925c54', 7)
        art += polygon('32282b', f'{foot-6},81 {foot+5},81 {foot+3},86 {foot-8},86')
    art += polygon(ink, '19,55 26,39 43,32 74,34 92,48 90,65 73,76 47,75 24,67')
    art += polygon('57413d', '24,55 31,43 46,38 72,38 84,46 88,59 76,64 59,70 45,67 30,63')
    art += polygon(stain, '24,53 42,51 51,58 56,70 43,75 28,63')
    for i in range(5):
        x = 50 + i * 5
        art += line('a28671', f'{x},49 {x-4},57 {x-2},64 {x+1},67', 1.8)
    for side in (-1, 1):
        def mirror(p):
            return ' '.join(f'{56 + side * x},{y+lean}' for x, y in p)
        antler = [(8, 32), (19, 20), (32, 12), (45, 10), (52, 2)]
        art += limb(mirror(antler), '977560', 'd7bda0', 4)
        for branch in [[(19,20),(14,11),(17,4)], [(31,13),(30,5),(26,2)], [(34,12),(44,19),(49,18)]]:
            art += limb(mirror(branch), '94735a', 'c6aa8c', 2)
        art += polygon('433238', mirror([(8,34),(23,30),(24,35),(13,41)]))
    art += polygon(ink, f'39,{31+lean} 48,{26+lean} 63,{25+lean} 72,{34+lean} 69,{52+lean} 63,{65+lean} 46,{64+lean} 39,{54+lean}')
    art += polygon(bone, f'42,{34+lean} 50,{29+lean} 62,{29+lean} 67,{36+lean} 65,{48+lean} 61,{59+lean} 49,{60+lean} 45,{53+lean}')
    art += polygon(stain, f'55,{33+lean} 65,{35+lean} 63,{47+lean} 57,{51+lean} 60,{58+lean} 52,{57+lean}')
    art += polygon('3a282d', f'43,{39+lean} 53,{41+lean} 52,{47+lean} 44,{45+lean}')
    art += polygon('3a282d', f'59,{41+lean} 67,{38+lean} 66,{45+lean} 60,{47+lean}')
    for x in (49, 62):
        art += oval('ffe1a1' if fury else 'e77b55', x, 43+lean, 2.7, 1.8)
    art += line('342227', f'49,{51+lean} 54,{53+lean} 61,{50+lean}', 2)
    art += polygon('272021', f'47,{57+lean} 63,{55+lean} 62,{64+lean} 49,{66+lean}')
    for x in range(49, 62, 3):
        art += polygon('d3b69d', f'{x},{57+lean} {x+2},{57+lean} {x+1},{62+lean}')
    return art


def demon(sway, lean, fury):
    ash, edge, fire = '3c2329', '9b473a', 'fc9a4e'
    art = oval('17151e', 55, 85, 39, 3)
    for side in (-1, 1):
        def mirror(p):
            return ' '.join(f'{56 + side * x},{y}' for x, y in p)
        wing = [(4,34),(21,21),(37,11),(52,13),(47,28),(54,47),(42,43),(40,60),(29,55),(12,65)]
        art += polygon('1d1623', mirror(wing))
        art += polygon('562d38', mirror([(13,37),(37,14),(48,16),(43,31),(47,43),(38,39),(37,54),(30,48),(16,58)]))
        art += line('a05c56', mirror([(17,42),(34,22),(47,15)]), 1.8)
        art += line('793940', mirror([(28,38),(34,48),(36,53)]), 1.5)
        foot = 17 + side * sway
        art += limb(mirror([(10,54),(16,70),(foot,83)]), ash, edge, 9)
        art += polygon('432731', mirror([(foot-5,82),(foot+4,80),(foot+12,85),(foot-4,87)]))
    art += polygon('24202a', '32,31 44,22 68,22 80,31 72,53 68,69 44,69 38,54')
    art += polygon('824139', f'34,{33+lean} 45,26 58,27 71,26 77,{34+lean} 67,52 63,65 48,66 43,51')
    art += polygon('df7050', '40,34 50,29 57,36 65,29 72,35 68,46 59,42 56,49 51,43 44,46')
    art += line('46272b', '56,34 53,44 58,48 54,55 58,64', 2.5)
    art += line('ffb16c', '51,45 48,50 51,55 47,62', 1.3)
    art += line('ff9a5f', '61,45 64,51 60,54', 1.3)
    for side in (-1, 1):
        hand = 34 if fury else 32 + sway * side
        hand_y = 43 if fury else 56
        art += limb(mirror([(17,33),(25,46),(hand,hand_y)]), ash, edge, 9)
        for i in range(3):
            art += line('ce967e', mirror([(hand-2+i*2,hand_y-1),(hand+2+i*2,hand_y+9-i)]), 1.5)
        art += polygon('211b21', mirror([(5,16),(12,10),(14,3),(20,1),(18,15),(12,25)]))
        art += line('d48465', mirror([(12,13),(15,7),(18,4)]), 1.6)
    art += polygon('382830', f'42,{15+lean} 48,{10+lean} 64,{10+lean} 70,{17+lean} 67,{28+lean} 59,{35+lean} 49,{32+lean} 44,{26+lean}')
    art += polygon('b67a66', f'45,{17+lean} 51,{12+lean} 62,{13+lean} 67,{18+lean} 62,{25+lean} 56,{29+lean} 49,{26+lean}')
    art += line('3b2528', f'45,{20+lean} 53,{21+lean} 56,{24+lean} 60,{21+lean} 66,{18+lean}', 4)
    art += line('ffe38f' if fury else fire, f'46,{19+lean} 53,{21+lean}', 1.8)
    art += line('ffe38f' if fury else fire, f'60,{21+lean} 66,{18+lean}', 1.8)
    art += polygon('280f19', f'50,{27+lean} 63,{26+lean} 61,{35+lean} 54,{38+lean}')
    art += line('e7baa0', f'52,{28+lean} 60,{28+lean}', 1.4)
    return art


def spider(sway, lean, fury):
    carapace, seam = '514354', '987788'
    art = oval('16131b', 56, 82, 45, 5)
    for side in (-1, 1):
        for index in range(4):
            step = sway * (-1 if index % 2 else 1) * side
            joint_x = 34 + index * 4
            joint_y = 22 + index * 9
            foot_x = 43 + (index % 2) * 8
            foot_y = 48 + index * 12 - abs(step)
            if fury and index == 3:
                foot_y -= 24
            points = f'{56+side*(10+index*2)},{47+index*3} {56+side*joint_x},{joint_y+step} {56+side*foot_x},{foot_y}'
            art += limb(points, carapace, seam, 5 - index * 0.4)
            art += oval('a78a98', 56+side*joint_x, joint_y+step, 2.2, 2.2)
    art += polygon('221a25', '32,21 42,9 65,7 79,15 90,37 82,54 67,69 43,65 26,46')
    art += polygon('5c485c', '33,24 44,13 64,12 77,19 83,34 77,49 67,57 45,56 31,44')
    for y in range(16, 46, 6):
        art += line(seam, f'38,{y+4} 49,{y} 61,{y-1} 75,{y+4}', 2)
    art += polygon('a05060', '52,16 61,14 64,20 59,28 62,39 53,43 50,30 47,25')
    art += polygon('24202a', f'36,{55+lean} 45,{44+lean} 67,{44+lean} 77,{55+lean} 67,{73+lean} 45,{73+lean}')
    art += polygon('98788d', f'39,{55+lean} 48,{48+lean} 62,{48+lean} 72,{55+lean} 66,{65+lean} 47,{66+lean}')
    for x, y, width in ((44,56,2),(51,58,3),(61,58,3),(68,56,2),(51,51,1.5),(61,51,1.5)):
        art += oval('562838', x, y+lean, width+1, width+1)
        art += oval('fff0bc' if fury else 'ff816e', x, y+lean, width, width*0.72)
    for side in (-1, 1):
        tip = 9 if fury else 4
        art += polygon('34252f', f'{56+side*17},{61+lean} {56+side*12},{76+lean} {56+side*tip},{81+lean} {56+side*5},{69+lean}')
        art += line('c9a7a4', f'{56+side*14},{65+lean} {56+side*11},{74+lean} {56+side*tip},{78+lean}', 1.7)
    return art


def bake():
    root = Path(__file__).resolve().parent
    poses = {'':(0,0,False), '_step1':(-4,1,False), '_step2':(4,-1,False),
             '_ready':(0,4,True), '_strike':(2,-1,True), '_fallen':(0,0,False)}
    with TemporaryDirectory() as temp:
        svg, png = Path(temp)/'boss.svg', Path(temp)/'boss.png'
        for name, draw in (('antlered',moose), ('cinder',demon), ('widow',spider)):
            for pose, arguments in poses.items():
                art = draw(*arguments)
                if pose == '_fallen':
                    art = f'<g transform="translate(103 5) rotate(90) scale(.92 1.07)">{art}</g>'
                svg.write_text(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}">{art}</svg>')
                subprocess.run(['rsvg-convert', str(svg), '-o', str(png)], check=True)
                subprocess.run(['magick', str(png), '-depth', '8', f'RGBA:{root/(name + pose + ".rgba")}'], check=True)


if __name__ == '__main__':
    bake()
