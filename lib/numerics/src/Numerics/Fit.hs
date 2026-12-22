-- | Finding the parameters that make a model agree best with measurements.
module Numerics.Fit (gaussNewton, slopesAt, withSlopes, solve) where

import Data.List (maximumBy)
import Data.Ord (comparing)

-- | Least squares by Gauss and Newton. Each round treats the residuals as
-- linear in the parameters, with the slopes found by changing one
-- parameter at a time, and solves for the best change.
--
-- Arguments: the residuals (each divided by its uncertainty) as a function
-- of the parameters, how much to change each parameter to find the slopes,
-- and a first guess. Gives every round's parameters, ending when a round
-- moves no parameter by more than a thousandth of its step.
gaussNewton :: ([Double] -> [Double]) -> [Double] -> [Double] -> [[Double]]
gaussNewton residuals steps = go (20 :: Int)
  where
    go k p
      | k == 0 || done = [p, p']
      | otherwise = p : go (k - 1) p'
      where
        r = residuals p
        slopes = [ [ (b - a) / h | (a, b) <- zip r (residuals (bump i h)) ] | (i, h) <- zip [0 ..] steps ]
        bump i h = [ if j == i then x + h else x | (j, x) <- zip [0 :: Int ..] p ]
        normal = [ [ dotp a b | b <- slopes ] | a <- slopes ]
        change = solve normal [ negate (dotp a r) | a <- slopes ]
        p' = zipWith (+) p change
        done = and (zipWith (\d h -> abs d < 1e-3 * h) change steps)
    dotp a b = sum (zipWith (*) a b)

-- | How the residuals change with one parameter, the i-th, by a change of h.
slopesAt :: ([Double] -> [Double]) -> [Double] -> Int -> Double -> [Double]
slopesAt residuals p i h = zipWith (\a b -> (b - a) / h) (residuals p) (residuals bumped)
  where bumped = [ if j == i then x + h else x | (j, x) <- zip [0 ..] p ]

-- | The same as 'gaussNewton' but with slopes that are known well enough
-- beforehand, which saves most of the work. Ends when no parameter moves
-- more than its tolerance.
withSlopes :: [[Double]] -> [Double] -> ([Double] -> [Double]) -> [Double] -> [[Double]]
withSlopes slopes tolerance residuals = go (12 :: Int)
  where
    normal = [ [ dotp a b | b <- slopes ] | a <- slopes ]
    dotp a b = sum (zipWith (*) a b)
    go k p
      | k == 0 || and (zipWith (\d h -> abs d < h) change tolerance) = [p, p']
      | otherwise = p : go (k - 1) p'
      where
        r = residuals p
        change = solve normal [ negate (dotp a r) | a <- slopes ]
        p' = zipWith (+) p change

-- | Solve a small linear system by elimination, after scaling it so that
-- metres and metres per second can share one matrix.
solve :: [[Double]] -> [Double] -> [Double]
solve m b = zipWith (*) scale (back (eliminate [ row ++ [y] | (row, y) <- zip scaled rhs ]))
  where
    scale = [ 1 / sqrt (row !! i) | (i, row) <- zip [0 ..] m ]
    scaled = [ zipWith (\s x -> s * si * x) scale row | (si, row) <- zip scale m ]
    rhs = zipWith (*) scale b
    eliminate [] = []
    eliminate rows = pivot : eliminate (map (drop 1 . reduce) rest)
      where
        (i, pivot) = maximumBy (comparing (abs . first . snd)) (zip [0 :: Int ..] rows)
        rest = [ r | (j, r) <- zip [0 ..] rows, j /= i ]
        reduce r = zipWith (\p x -> x - first r / first pivot * p) pivot r
    back = foldr (\row xs -> let (a, cs) = (first row, drop 1 row)
                             in (last cs - sum (zipWith (*) cs xs)) / a : xs) []
    first = foldr const 0
