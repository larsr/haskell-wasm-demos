-- | Checks our NRLMSISE-00 air density against Orekit's, at many moments and
-- places, with the same space weather.
--
-- Usage: check-msis FILE [UT1FILE]
--
-- FILE is orekit.txt from src/export_density.py. Its times are UTC, but
-- Orekit gives UT1 to the model. UT1FILE has UT1 - UTC in seconds for each
-- line of FILE. Without it the two are taken to be equal, and the agreement
-- is limited to a few parts in 10⁶, and to 1 in 100 within a second of
-- midnight, where the day number may differ.
module Main (main) where

import Control.Exception (evaluate)
import Data.List (sort)
import Orbit.Density.Msis
import Orbit.Parse (table)
import Orbit.Place (Moment (..))
import qualified Orbit.Place as Place
import Orbit.Vec (V3 (..))
import System.CPUTime (getCPUTime)
import System.Environment (getArgs)
import Text.Printf (printf)

main :: IO ()
main = do
  args <- getArgs
  (rows, offsets) <- case args of
    [file] -> (\t -> (t, repeat 0)) <$> table file
    [file, ut1] -> (,) <$> table file <*> (concat <$> table ut1)
    _ -> error "usage: check-msis FILE [UT1FILE]"
  let points = concat (zipWith point offsets rows)
      diffs = [ (height i, abs (density i / rho - 1)) | (i, rho) <- points ]
      band :: String -> Double -> Double -> IO ()
      band name lo hi = report name [ d | (h, d) <- diffs, h >= lo * 1000, h < hi * 1000 ]
  printf "NRLMSISE-00 against Orekit, relative difference in density\n"
  printf "%-14s %7s %10s %10s\n" "height (km)" "points" "median" "largest"
  sequence_ [ band (printf "%.0f - %.0f" lo hi) lo hi | (lo, hi) <- zip edges (drop 1 edges) ]
  report "all" (map snd diffs)

  -- shift the hour a little each round, so that no work can be reused
  _ <- evaluate (sum (map snd points))
  start <- getCPUTime
  let rounds = 20 :: Int
      again = [ i { localTime = localTime i + 1e-6 * fromIntegral k } | k <- [1 .. rounds], (i, _) <- points ]
  _ <- evaluate (sum (map density again))
  end <- getCPUTime
  printf "%.1f microseconds per call\n"
    (fromIntegral (end - start) / 1e6 / fromIntegral (rounds * length points) :: Double)
  where
    edges = [0, 32.5, 72.5, 123.435, 200, 300, 450, 600, 800, 1000, 1500] :: [Double]

report :: String -> [Double] -> IO ()
report name ds = case drop (length ds `div` 2) (sort ds) of
  [] -> pure ()
  middle : _ -> printf "%-14s %7d %10.1e %10.1e\n" name (length ds) middle (maximum ds)

-- | One line of the file: the model's input and Orekit's density.
point :: Double -> [Double] -> [(Input, Double)]
point ut1 (day : sec : x : y : z : sx : sy : sz : la : lo : h : rho : _ : _ : flux : fluxMean : rest) =
  [(Input { dayOfYear = Place.dayOfYear (Moment (round day + over) 0)
          , secondOfDay = s - 86400 * fromIntegral over
          , latitude = la, longitude = lo, height = h
          , localTime = apparentTime (V3 sx sy sz) (V3 x y z)
          , f107 = flux, f107a = fluxMean, aps = take 7 rest }, rho)]
  where
    s = sec + ut1
    over = floor (s / 86400) -- UT1 may be in the day before or after
point _ _ = []
