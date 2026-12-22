import sys
def short(s):
    s = s.replace(' ', '')
    m, e = s.split('E')
    if float(m) == 0: return '0'
    m = m.rstrip('0')
    r = m + ('' if int(e) == 0 else f'e{int(e)}')
    assert float(r) == float(s)
    return r
rows = []
for l in open(sys.argv[1]).read().split('\n')[2:]:
    if not l.strip(): continue
    n = int(l[:4]); v = [l[4+22*k:4+22*k+13] for k in range(9)]
    assert float(v[6].replace(' ','')) == 0 # atomic nitrogen
    rows.append((n, [short(x) for k, x in enumerate(v) if k != 6]))
assert [n for n, _ in rows] == list(range(1, 94))
print('''{-# LANGUAGE OverloadedStrings #-}

-- | The coefficients of DTM2000 (Bruinsma, Thuillier and Barlier, 2003),
-- for "Predictions.Density.Dtm". Made by a script from the file dtm_2000.txt that
-- comes with Orekit (Apache License 2.0); do not edit by hand.
--
-- Left out: the uncertainties, and the column for atomic nitrogen, which
-- is zero all the way down.
module Predictions.Density.DtmTables
  ( Column
  , tempInf, temp120, slope120
  , hydrogen, helium, oxygen, nitrogen2, oxygen2
  ) where

import Data.Array.Unboxed (UArray, listArray)
import qualified Data.ByteString.Char8 as B
import Table.Text (number)

-- | The coefficients of one quantity, numbered from 1 as in the paper and
-- in the original Fortran.
type Column = UArray Int Double

-- | Temperature far up, temperature at 120 km (K), and its slope there (K/km).
tempInf, temp120, slope120 :: Column
tempInf = column 1
temp120 = column 7
slope120 = column 8

-- | Particles per cm³ at 120 km: H, He, O, N2 and O2.
hydrogen, helium, oxygen, nitrogen2, oxygen2 :: Column
hydrogen = column 2
helium = column 3
oxygen = column 4
nitrogen2 = column 5
oxygen2 = column 6

column :: Int -> Column
column k = listArray (1, length rows) [ number v | row <- rows, v <- take 1 (drop k row) ]

rows :: [[B.ByteString]]
rows = map B.words (B.lines table)

-- One string, not a list of numbers, as GHC compiles long lists slowly.
table :: B.ByteString
table =
  "\\''')
w = [max(len(r[1][k]) for r in rows) for k in range(8)]
print('  \\#   ' + ' '.join(h.rjust(x) for h, x in zip(['Tinf','H','He','O','N2','O2','T120','slope'], w)) + '\\n\\') if 0 else None
for n, v in rows:
    print(f'  \\{n:2d} ' + ' '.join(x.rjust(m) for x, m in zip(v, w)) + '\\n\\')
print('  \\"')
