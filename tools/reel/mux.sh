#!/bin/zsh
# mux.sh <silent.mp4> <outdir>
set -e
cd ${0:A:h}
V=$1; O=$2; mkdir -p $O
VO=/Users/eemanmajumder/code_shit/caramel-2/generations
D=$(ffprobe -v error -show_entries format=duration -of csv=p=0 $V)
B=$(python3 -c "print(60/130)")
T2=$(python3 -c "print(int((32.45*60/130)*1000))")
# voice: light EQ + compression, both lines placed on the timeline
ffmpeg -y -loglevel error -i $VO/vo1.wav -i $VO/vo2.wav -filter_complex "[0]aresample=48000,adelay=60|60,highpass=f=90,acompressor=threshold=-20dB:ratio=3:attack=5:release=120,volume=1.6[a];[1]aresample=48000,adelay=${T2}|${T2},highpass=f=90,acompressor=threshold=-20dB:ratio=3:attack=5:release=120,volume=1.6[b];[a][b]amix=inputs=2:normalize=0,apad,atrim=end=${D}[vo]" -map "[vo]" -ac 2 vo.wav
# full mix: beat ducked under voice
ffmpeg -y -loglevel error -i beat.wav -i vo.wav -filter_complex "[0]atrim=end=${D},volume=0.9[m];[1]asplit[v1][v2];[m][v1]sidechaincompress=threshold=0.03:ratio=6:attack=10:release=250[d];[d][v2]amix=inputs=2:normalize=0,loudnorm=I=-12:TP=-1:LRA=9[out]" -map "[out]" -ar 48000 full.wav
# instagram layer: sfx + voice only (pick the trending song inside Instagram)
ffmpeg -y -loglevel error -i sfx.wav -i vo.wav -filter_complex "[0]atrim=end=${D},volume=0.8[s];[s][1]amix=inputs=2:normalize=0,loudnorm=I=-14:TP=-1.5[out]" -map "[out]" -ar 48000 iglayer.wav
ffmpeg -y -loglevel error -i $V -i full.wav -map 0:v -map 1:a -c:v copy -c:a aac -b:a 320k -shortest -movflags +faststart $O/MacRemote-reel-with-music.mp4
ffmpeg -y -loglevel error -i $V -i iglayer.wav -map 0:v -map 1:a -c:v copy -c:a aac -b:a 320k -shortest -movflags +faststart $O/MacRemote-reel-for-instagram-song.mp4
cp $V $O/MacRemote-reel-silent.mp4
# cover from the end card
ffmpeg -y -loglevel error -ss $(python3 -c "print(34.9*60/130)") -i $V -frames:v 1 -q:v 2 $O/MacRemote-reel-cover.jpg
ls -la $O
