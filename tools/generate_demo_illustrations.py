"""Create original schematic illustrations for bundled demo thumbnails (Pillow)."""
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
NAMES = ['demo-image-01.jpg', 'demo-image-02.jpg', 'bg-masthead.jpg']

def illustration(index: int) -> Image.Image:
    image = Image.new('RGB', (1280, 800), ['#E8EEE3','#DCEAE7','#EDE9DD'][index])
    d = ImageDraw.Draw(image)
    d.ellipse((870,90,1040,260), fill='#DB9255')
    for layer, color in enumerate(['#AEC2AD','#7F9C85','#40694E','#244733']):
        base=330+layer*100
        points=[(0,800),(0,base+90)]
        points += [(x,base+((x//130+index+layer)%3)*48) for x in range(0,1400,130)]
        points += [(1280,800)]
        d.polygon(points, fill=color)
    if index==1:
        d.polygon([(510,800),(720,800),(820,590),(640,510),(750,420),(690,400),(560,515),(680,605)], fill='#C3DED7')
    elif index==2:
        for x,y in [(120,520),(280,590),(920,540),(1100,620)]:
            d.rectangle((x+17,y,x+25,y+130),fill='#183B29')
            d.polygon([(x+21,y-80),(x-40,y+70),(x+82,y+70)],fill='#365C40')
    else:
        d.line([(670,800),(790,715),(650,610),(730,550),(660,475)], fill='#F4EED9', width=22, joint='curve')
    d.rounded_rectangle((42,38,190,100), radius=22, fill='#F7F8EF')
    d.text((64,61),f'DEMO / 0{index+1}',fill='#244733')
    return image

def generate(destination: Path):
    destination.mkdir(parents=True, exist_ok=True)
    for index,name in enumerate(NAMES): illustration(index).save(destination/name, quality=92)

if __name__=='__main__':
    import argparse
    parser=argparse.ArgumentParser();parser.add_argument('--output',type=Path,default=ROOT/'assets/photos')
    generate(parser.parse_args().output)
