-- | Functions of time, known at increasing times and interpolated between.
module Numerics.Samples
  ( Samples, samples, linear, cubicV3, turning
  ) where

import Data.Array.Unboxed (UArray, bounds, listArray, (!))
import Geometry.Vector

-- | Times, and for each time a fixed number of values.
data Samples = Samples
  { times :: !(UArray Int Double)
  , width :: !Int
  , values :: !(UArray Int Double)
  }

samples :: [(Double, [Double])] -> Samples
samples rows = Samples (arr (map fst rows)) w (listArray (0, n * w - 1) (concatMap snd rows))
  where
    n = length rows
    w = case rows of { (_, v) : _ -> length v; [] -> 0 }
    arr xs = listArray (0, n - 1) xs

value :: Samples -> Int -> Int -> Double
value s i j = values s ! (i * width s + j)

v3 :: Samples -> Int -> Int -> V3 Double
v3 s i j = V3 (value s i j) (value s i (j + 1)) (value s i (j + 2))

-- | The last index whose time is at or before t, kept inside [lo, hi].
before :: Samples -> Int -> Int -> Double -> Int
before s lo hi t = go lo hi
  where
    go a b | a >= b = a
           | times s ! m <= t = go m b
           | otherwise = go a (m - 1)
      where m = (a + b + 1) `div` 2

size :: Samples -> Int
size = (+ 1) . snd . bounds . times

-- | Linear interpolation of column j; constant beyond the ends.
linear :: Samples -> Int -> Double -> Double
linear s j t
  | t <= times s ! 0 = value s 0 j
  | t >= times s ! n = value s n j
  | otherwise = let a = value s i j; b = value s (i + 1) j
                    u = (t - times s ! i) / (times s ! (i + 1) - times s ! i)
                in a + u * (b - a)
  where
    n = size s - 1
    i = before s 0 (n - 1) t

-- | Cubic (Lagrange) interpolation of a vector in columns j, j+1, j+2,
-- through the two samples on each side.
cubicV3 :: Samples -> Int -> Double -> V3 Double
cubicV3 s j t = vsum [ basis k *^ v3 s (i0 + k) j | k <- [0 .. 3] ]
  where
    i0 = before s 0 (size s - 4) (t - (times s ! 1 - times s ! 0))
    tk k = times s ! (i0 + k)
    basis k = product [ (t - tk m) / (tk k - tk m) | m <- [0 .. 3], m /= k ]

-- | A rotation stored as a 3x3 matrix, row by row, in columns j to j+8,
-- turning at a constant rate between samples.
turning :: Samples -> Int -> Double -> Rot Double
turning s j t = slerp (at i) (at (i + 1)) ((t - times s ! i) / (times s ! (i + 1) - times s ! i))
  where
    i = before s 0 (size s - 2) t
    at k = fromRows (v3 s k j) (v3 s k (j + 3)) (v3 s k (j + 6))
