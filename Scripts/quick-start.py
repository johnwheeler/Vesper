#!/usr/bin/env python3
"""Regenerate the one-page musician's guide on macOS after running Scripts/icon.sh."""
import math
from pathlib import Path
from reportlab.pdfgen import canvas
from reportlab.lib.colors import HexColor
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.lib.utils import simpleSplit
from pypdf import PdfReader

root=Path(__file__).resolve().parents[1]
output=root/"output/pdf/Vesper Quick Start.pdf"
output.parent.mkdir(parents=True,exist_ok=True)
for alias,family,idx in [("Regular","Avenir Next",5),("Strong","Avenir Next",2),("Bold","Avenir Next",0),("Mono","Menlo",1)]:
    pdfmetrics.registerFont(TTFont(alias,f"/System/Library/Fonts/{family}.ttc",subfontIndex=idx))
W,H=612,792
c=canvas.Canvas(str(output),pagesize=(W,H),invariant=True)
c.setTitle("Vesper | Quick Start")
c.setAuthor("Vesper")
navy="#171933";purple="#6842AA";teal="#146758";body="#353B57";light="#DCE0EB";muted="#515D7D"
def text(x,y,value,size=10.5,font="Regular",color=body):
    c.setFillColor(HexColor(color));c.setFont(font,size);c.drawString(x,H-y,value)
def para(x,y,width,words,size=10.4,leading=14.4,font="Regular",color=body):
    for line in simpleSplit(words,font,size,width):
        text(x,y,line,size,font,color)
        y+=leading
    return y
def rect(x,y,w,h,r,color):
    c.setFillColor(HexColor(color));c.roundRect(x,H-y-h,w,h,r,stroke=0,fill=1)
def line(x,y,end,color=light):
    c.setStrokeColor(HexColor(color));c.setLineWidth(0.7);c.line(x,H-y,end,H-y)
rect(0,0,W,114,0,navy)
c.saveState()
c.setLineWidth(.55)
for i in range(28):
    c.setStrokeColorRGB(.32+.009*i,.24+.011*i,.63+.011*i)
    p=c.beginPath()
    for x in range(312,625,2):
        f=(x-312)/305
        y=H-68+(.8*i-8)+20*math.sin(7*f+i*.061)*f+9*math.cos(3*f+i*.16)*f
        if x==312:p.moveTo(x,y)
        else:p.lineTo(x,y)
    c.drawPath(p)
c.restoreState()
c.drawImage(str(root/'.build/Vesper.iconset/icon_128x128.png'),26,H-87,66,66,mask="auto")
text(99,54,"Vesper",32,"Bold","#FFFFFF")
text(100,78,"QUICK START    /    MACOS   0.3",9.6,"Mono","#CEBFFF")
text(35,151,"Start with your own sounds.",21,"Bold",navy)
text(36,173,"New projects open with five empty MIDI tracks. Each track needs an instrument to make sound.",11.4,"Regular",body)
line(36,191,576)
def block(num,y,title,copy):
    text(36,y-1,f"{num:02}",11.6,"Mono",purple)
    text(65,y,title,14.5,"Bold",navy)
    return para(65,y+20,301,copy)
end=block(1,218,"Give a track a voice",
    "Select a track. Click Add instrument in the channel strip on the left and choose an installed Audio Unit or VST3. Click the plug-in name to open its editor. Choose Pattern to add a rhythm. Press Space to play or stop.")
assert end<323,end
end=block(2,325,"Find a hi-hat by ear",
    "On a Bass pattern, load a drum kit and press N. Play or drag across the keys. Try MIDI 42, then use the arrow keys to listen one note at a time. Choose Drum lane, Closed hat, then Apply. The rhythm moves to that lane in every section. Esc closes the keyboard without writing a note.")
assert end<452,end
end=block(3,449,"Hold a chord across bars",
    "Try Hold on Chords. Select the first bar and Shift-click the last. Press T to hold the first chord through the range. To start later, click a step number first. Use the arrow by Tie to set the last bar. Untie restores the original hits.")
assert end<553,end
end=block(4,556,"Let the kick control the bass",
    "On the bass track, click Add effect. Choose a compressor with a sidechain input. Under the insert, open Sidechain and pick the kick track. Enable external input in the plug-in if needed. The signal comes straight from the instrument, even if you mute its channel.")
assert end<677,end
rect(382,205,194,466,12,"#F1F1FA")
text(399,232,"In the editor",13.5,"Bold",navy)
items=[("N","Audition notes"),("T","Tie or untie"),("G","Groove and swing"),("E","Explore ideas"),("L","Lock a dimension"),("V","Create a variation"),("M","Open the mixer")]
for i,(key,action) in enumerate(items):
    y=254+i*19
    text(399,y,key,9.1,"Mono",purple)
    text(428,y,action,9.55)
line(399,389,559,"#D1D2E6")
text(399,413,"Change one note",13,"Bold",navy)
end=para(399,434,160,"Click its step number, press N and listen. Choose Step and click Apply. Command-click to select separate steps. Shift-click for a range.",9.7,13.6)
assert end<521,end
line(399,521,559,"#D1D2E6")
text(399,546,"Explore a phrase",13,"Bold",navy)
end=para(399,567,160,"Select bars, choose a dimension and press E. Try 1 through 8. Hold 0 to compare with the original. Press R for another set, Return to keep a choice or Esc to cancel.",9.7,13.6)
assert end<667,end
rect(36,687,540,72,11,"#E4F6F1")
text(51,710,"Save and export",12.4,"Bold",teal)
para(51,728,503,"Command-S saves your project. Command-B exports the song as a stereo WAV with your plug-ins. Choose File > Export Song as MIDI to take editable notes, including silent MIDI tracks, to another app.",10.1,13.4)
text(36,779,"VESPER   /   QUICK START",8.1,"Mono",muted)
text(515,779,"1  /  1",8.1,"Mono",muted)
c.showPage();c.save()
pdf=PdfReader(output)
assert len(pdf.pages)==1 and all(term in pdf.pages[0].extract_text() for term in ("Closed hat","Sidechain","Untie","WAV","MIDI"))
print(output)
