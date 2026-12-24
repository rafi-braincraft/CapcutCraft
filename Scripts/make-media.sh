#!/bin/zsh
# make-media.sh [folder] : makes the clips and photos the self-test works with. Needs ffmpeg and a Mac (its voice speaks the speech clips).
d=${1:-${TMPDIR:-/tmp}/capcutcraft-media}; mkdir -p $d; cd $d; f() { ffmpeg -y -loglevel error "$@" || echo "ffmpeg failed: $@" }
v=(-c:v h264_videotoolbox -pix_fmt yuv420p)
# Red, then green after two seconds, with a tone.
f -f lavfi -i "color=red:s=1280x720:r=30:d=2" -f lavfi -i "color=lime:s=1280x720:r=30:d=2" -f lavfi -i "sine=440:d=4" -filter_complex "[0][1]concat=n=2:v=1[v]" -map "[v]" -map 2:a $v -b:v 2M -c:a aac a.mp4
# Moving pattern, upright, with a click every half second (120 beats a minute).
f -f lavfi -i "testsrc2=s=720x1280:r=30:d=6" -f lavfi -i "aevalsrc='0.8*sin(2*PI*90*t)*exp(-25*mod(t,0.5))':d=6" $v -b:v 4M -c:a aac b.mp4
# A blue square on a green screen.
f -f lavfi -i "color=0x00ff00:s=1280x720:r=30:d=3" -vf "drawbox=x=490:y=210:w=300:h=300:color=blue:t=fill" $v -b:v 2M green.mp4
# Speech with a filler word and pauses.
say -o s.aiff "Um, welcome to my channel. [[slnc 1500]] Today we are making a short video."
f -f lavfi -i "gradients=s=1280x720:r=30:d=9:speed=0.05" -i s.aiff -shortest $v -b:v 3M -c:a aac speech.mp4
say -o s2.aiff "Um, welcome to my channel. [[slnc 1500]] Today we are making a short video. [[slnc 1200]] First, open the camera. [[slnc 1800]] Then press the red button."
rm -f long.m4a; afconvert -f m4af -d aac s2.aiff long.m4a; rm s2.aiff
# Photos: fine detail, and flat areas next to a busy one.
f -f lavfi -i "mandelbrot=s=1600x1200" -frames:v 1 photo.jpg
f -f lavfi -i "gradients=s=1200x1200:c0=0xc86b3c:c1=0x3c7a9a:c2=0xd8c9a0:nb_colors=3:seed=4" -f lavfi -i "cellauto=s=1200x1200:rule=110" \
  -filter_complex "[1]format=rgb24,scale=1200:1200[c];[0]format=rgb24[g];[g][c]blend=all_mode=softlight:all_opacity=0.5,drawbox=300:300:350:350:0xe0a080:fill,drawbox=700:600:300:300:0x305030:fill" -frames:v 1 detail.jpg
# Every shape of picture.
for r in 1080x1920 1080x2520 1080x1080 1920x1080 2560x1080 1080x1440 600x2400 2400x600; do
  f -f lavfi -i "testsrc2=s=$r" -frames:v 1 p$r.jpg; f -f lavfi -i "testsrc2=s=${r}:r=30:d=2" -c:v libx264 -preset ultrafast -crf 30 -pix_fmt yuv420p v$r.mp4; done
f -f lavfi -i "testsrc2=s=8000x1300:d=0.1" -frames:v 1 -q:v 3 pano.jpg; f -f lavfi -i "testsrc2=s=1170x9000:d=0.1" -frames:v 1 -q:v 3 long.jpg
# Something that stands out clearly, still and moving. macOS brings an owl on white; any such photo does.
[[ -f subject.jpg ]] || sips -s format jpeg -Z 1400 "${OWL:-/Library/User Pictures/Animals/Owl.heic}" --out subject.jpg > /dev/null || echo "Put a photo of one thing on white here as subject.jpg."
[[ -f subject.jpg ]] && f -f lavfi -i "color=0xb8bcc4:s=1280x720:r=30:d=2" -loop 1 -i subject.jpg -filter_complex "[1]scale=560:560,format=rgba,colorkey=0xffffff:0.08:0.04[o];[0][o]overlay=x='300+80*t':y=160:shortest=1" -t 2 -c:v libx264 -pix_fmt yuv420p -crf 18 subject.mp4
# A person: portrait.jpg (a face), scene.jpg (2160 x 2160, the same person in front of a view) and person.mp4 made from it.
# Use a painting or a drawing, not a photo of somebody. The photo, craft, refocus and exportquality groups need them.
[[ -f scene.jpg ]] && f -loop 1 -framerate 30 -t 3 -i scene.jpg -vf "zoompan=z='1+0.0022*on':x='iw/2-(iw/zoom/2)+on*0.6':y='ih/2-(ih/zoom/2)':d=1:s=1080x1080:fps=30,format=yuv420p" -c:v hevc_videotoolbox -b:v 14M -tag:v hvc1 person.mp4 || echo "Add portrait.jpg and scene.jpg (see the end of this script) and run it again."
ls | tr '\n' ' '; echo; echo "in $PWD"
