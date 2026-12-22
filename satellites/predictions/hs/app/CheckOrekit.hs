-- | Checks this library against Orekit, part by part, from the files that
-- src/export_check.py writes:
--
--   1. the gravity coefficients at the cut-off,
--   2. every force at 57 states along the prediction,
--   3. the whole 7-day prediction, integrated here from the same start,
--   4. our own fit to the 24 hours before the cut-off, and its prediction.
--
-- Usage: check-orekit DIR GRAVITY-FILE [STEP]
module Main (main) where

import Control.Monad (forM_, when)
import Predictions.Case
import Predictions.Compare
import Numerics.Fit
import Predictions.Force
import Predictions.Gravity
import Predictions.Motion
import Table.Text
import Geometry.Vector
import Time (later, seconds)
import System.Environment (getArgs)
import Text.Printf (printf)

main :: IO ()
main = do
  args <- getArgs
  let (dir, gfc, h) = case args of
        [d, g] -> (d, g, 60)
        [d, g, s] -> (d, g, read s)
        _ -> error "usage: check-orekit DIR GRAVITY-FILE [STEP]"
  c <- loadCase dir gfc
  printf "%s, step %.0f s\n\n" (title c) h
  coefs <- table (dir ++ "/coef.txt")
  checkCoefficients c coefs
  states <- table (dir ++ "/states.txt")
  checkForces c states
  orekit <- table (dir ++ "/orekit.txt")
  let theirs = [ s | Just s <- map rowState orekit ]
  checkPrediction c h theirs
  checkFit c h theirs

checkCoefficients :: Case -> [[Double]] -> IO ()
checkCoefficients c rows =
  printf "1. Gravity coefficients: %d pairs, largest difference %.1e (C20 is 4.8e-4)\n\n"
    (length diffs) (maximum diffs)
  where
    diffs = [ max (abs (x - x')) (abs (y - y')) | [n, m, x, y] <- rows
            , let (x', y') = normalised (field c) (epoch c) (round n, round m) ]

checkForces :: Case -> [[Double]] -> IO ()
checkForces c rows = do
  printf "2. Forces at %d states\n   %-10s %14s %14s %10s\n" (length rows) "force" "size (m/s2)" "largest diff" "relative"
  forM_ (zip [0 ..] (allForces exact (orekitCd c))) $ \(k, (name, f)) -> do
    let pairs = [ (f (env c t) s, V3 x y z)
                | r@(t : _) <- rows, Just s <- [rowState r], x : y : z : _ <- [drop (7 + 3 * k) r] ]
        size = maximum [ norm o | (_, o) <- pairs ]
        diff = maximum [ norm (a ^-^ o) | (a, o) <- pairs ]
    when (size > 0) $ printf "   %-10s %14.3e %14.1e %10.1e\n" name size diff (diff / size)
  putStrLn ""
  where
    -- Orekit works the coefficients out at every moment, not once an hour
    exact = (forces c) { field40 = gravity (coeffsAt (field c) . (\t -> later (seconds t) (epoch c))) }

-- | Predictions at 0, 60, 120, ... seconds for 7 days.
predict :: Case -> Double -> Double -> State -> [State]
predict c h cd start = take (7 * 1440 + 1) (map snd (every (round (60 / h)) path))
  where path = propagate (extrapolated 4) h (env c) (total (map snd (allForces (forces c) cd))) start

checkPrediction :: Case -> Double -> [State] -> IO ()
checkPrediction c h theirs = do
  printf "3. Seven days from Orekit's start: difference to Orekit (m), and errors against the precise orbit (km)\n"
  printf "   %4s %10s %10s %10s %10s %10s\n" "day" "radial" "along" "cross" "ours" "Orekit"
  report c theirs (predict c h (orekitCd c) (orekitStart c))

report :: Case -> [State] -> [State] -> IO ()
report c theirs ours = do
  forM_ [1, 2, 3, 5, 7] $ \day -> do
    let k = day * 1440 :: Int
        V3 r a x = rtn (theirs !! k) (ours !! k)
        off s = case lookup (60 * fromIntegral k) (precise c) of
          Just p -> norm (pos s ^-^ pos p) / 1000
          Nothing -> 0 / 0
    printf "   %4d %10.4f %10.4f %10.4f %10.4f %10.4f\n" day r a x (off (ours !! k)) (off (theirs !! k))
  printf "   largest difference %.3f m\n\n" (maximum (zipWith (\a b -> norm (pos a ^-^ pos b)) ours theirs))

-- | Fit the start and the drag coefficient to the precise orbit every 5
-- minutes over the 24 hours before the cut-off, as the pilot did.
checkFit :: Case -> Double -> [State] -> IO ()
checkFit c h theirs = do
  let wanted = [ (t, s) | (t, s) <- precise c, t <= 0, t >= -86400, (round t :: Int) `mod` 300 == 0 ]
      n = round (300 / h) :: Int
      path p = every n (propagate (extrapolated 4) (-h) (env c)
                 (total (map snd (allForces (forces c) (cdOf p)))) (stateOf p))
      stateOf p = case p of
        x : y : z : vx : vy : vz : _ -> State (V3 x y z) (V3 vx vy vz)
        _ -> error "six numbers make a state"
      cdOf p = case drop 6 p of { k : _ -> k; [] -> 0 }
      pairs p = [ (s, m) | (point, (_, s)) <- zip known (path p), Just m <- [point] ]
      known = [ lookup (-300 * fromIntegral k) wanted | k <- [0 .. 288 :: Int] ]
      residuals p = concat [ map (/ 0.05) (parts (pos s ^-^ pos m)) ++ map (/ 1e-4) (parts (vel s ^-^ vel m))
                           | (s, m) <- pairs p ]
      parts (V3 x y z) = [x, y, z]
      State r0 v0 = maybe (orekitStart c) id (lookup 0 wanted)
      withCd = hasAir (forces c)
      guess = parts r0 ++ parts v0 ++ [ 2.3 | withCd ]
      rounds = gaussNewton residuals (replicate 3 1 ++ replicate 3 1e-3 ++ [ 0.01 | withCd ]) guess
      best = last rounds
      rms = sqrt (sum sq / fromIntegral (length sq)) where sq = [ norm (pos s ^-^ pos m) ^ (2 :: Int) | (s, m) <- pairs best ]
      State r v = stateOf best
  printf "4. Our own fit: %d rounds, residual %.3f m rms (Orekit %.3f)\n" (length rounds - 1) (rms :: Double) (orekitRms c)
  when withCd $ printf "   drag coefficient %.6f (Orekit %.6f)\n" (cdOf best) (orekitCd c)
  printf "   start differs from Orekit's by %.4f m and %.2e m/s\n"
    (norm (r ^-^ pos (orekitStart c))) (norm (v ^-^ vel (orekitStart c)))
  printf "   and its prediction, as in 3:\n"
  report c theirs (predict c h (cdOf best) (stateOf best))

every :: Int -> [a] -> [a]
every n xs = case xs of
  x : _ -> x : every n (drop n xs)
  [] -> []
