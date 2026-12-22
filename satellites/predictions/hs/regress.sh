#!/bin/sh
# Runs the checks and a sample of the predictions with the programs in build/,
# and writes what they print to OUTDIR, one file each. Two runs of the same
# code must give the same files: compare a run after a change with one before
# (diff -r BEFORE AFTER). Timings are blanked out.
#
# Usage: hs/regress.sh OUTDIR      (from satellites/predictions, after hs/build.sh)
set -e
out=$1; mkdir -p "$out"
b=hs/build; g=data/gravity/eigen-6s.gfc; sw=data/sw
untimed() { sed -E 's/[0-9.]+ (µs|ms|s)([ ,]|$)/<time>\2/g' | grep -v -i "cpu\|seconds\|time:" || true; }
for d in check/*/; do
  d=${d%/}; [ -f $d/sgp4.txt ] || continue; n=$(basename $d)
  $b/CheckSgp4.exe $d/sgp4.txt | untimed > "$out/check-sgp4-$n.txt"
  $b/CheckOrekit.exe $d $g | untimed > "$out/check-orekit-$n.txt"
  $b/CompareGeometric.exe $d $g | untimed > "$out/compare-geometric-$n.txt"
  $b/Contributions.exe $d $g | untimed > "$out/contributions-$n.txt"
done
$b/CheckMsis.exe check/density/orekit.txt check/density/ut1.txt | untimed > "$out/check-msis.txt"
$b/CheckDtm.exe check/density/orekit.txt $sw/SW-observed.txt | untimed > "$out/check-dtm.txt"
$b/CheckJb2008.exe check/density/orekit.txt $sw/SOLFSMY.TXT $sw/DTCFILE.TXT | untimed > "$out/check-jb2008.txt"
# the density models against GRACE-FO in a quiet and a stormy month, and our
# own model fitted to CHAMP and GRACE (every 300th point, 2001-2017)
$b/ScoreDensity.exe $sw/SW-observed.txt $sw/SOLFSMY.TXT $sw/DTCFILE.TXT 60676 60706 6 data/density/GRACEFO-1.txt | untimed > "$out/score-density-quiet.txt"
$b/ScoreDensity.exe $sw/SW-observed.txt $sw/SOLFSMY.TXT $sw/DTCFILE.TXT 60430 60460 6 data/density/GRACEFO-1.txt | untimed > "$out/score-density-storm.txt"
$b/FitDensity.exe $sw/SW-observed.txt 52000 58000 300 data/density/CHAMP.txt data/density/GRACE-1.txt | untimed > "$out/fit-density.txt"
# predictions: every method on a few cases, as in out/hs and out/hs-spring
mkdir -p "$out/evaluate" "$out/evaluate-spring"
for c in 2022-01-03/GRACEFO-1 2023-06-19/Swarm-1 2025-03-10/Swarm-2; do
  [ -d cases/$c ] && $b/Evaluate.exe $sw $g "$out/evaluate" cases/$c > /dev/null
done
for c in 2024-05-10/GRACEFO-1 2024-05-11/Sentinel-1A 2024-06-14/Sentinel-6A; do
  [ -d cases/$c ] && METHODS="simple_act simple_fc msis3h_act" $b/Evaluate.exe $sw $g "$out/evaluate-spring" cases/$c > /dev/null
done
echo "$(find "$out" -type f | wc -l) files in $out"
