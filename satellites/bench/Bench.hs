{-# LANGUAGE BangPatterns #-}
-- | Speed of Sgp4.hs: sets up every satellite in an elements file (see
-- elements.mjs), then moves all of them to a series of times.
--
-- Usage: Bench ELEMENTS JD0 STEPS STEP_MINUTES
--
-- Prints the time for setting up and for propagating, and a checksum (the
-- sum of all x + y + z) so that the work cannot be skipped and results can
-- be compared between implementations.
module Main (main) where

import Control.Exception (evaluate)
import Data.List (foldl')
import GHC.Clock (getMonotonicTime)
import Sgp4
import System.Environment (getArgs)
import Text.Printf (printf)

data Sat = Sat !Satrec !Double -- the satellite and its epoch's Julian date

readSat :: String -> Sat
readSat line = case words line of
  [_, year, days, bstar0, ecc, argp, incl, ma, n, node] ->
    let (el, jd) = fromOmm (read year) (r days) (r bstar0) (r ecc) (r argp) (r incl) (r ma) (r n) (r node)
     in Sat (sgp4init Improved el) jd
  _ -> error ("bad line: " ++ line)
  where
    r = read :: String -> Double

-- | One time step: the sum of all coordinates and the number of errors.
sweep :: [Sat] -> Double -> (Double, Int)
sweep sats jd = foldl' one (0, 0) sats
  where
    one (!acc, !errs) (Sat s epochJd) =
      sgp4 s ((jd - epochJd) * 1440.0) (const (acc, errs + 1)) (\x y z _ _ _ -> (acc + x + y + z, errs))

main :: IO ()
main = do
  [file, jd0s, stepsS, stepMinS] <- getArgs
  let jd0 = read jd0s :: Double
      steps = read stepsS :: Int
      stepDays = read stepMinS / 1440.0 :: Double
  text <- readFile file
  sats0 <- evaluate (length (lines text)) >> pure (lines text)

  t0 <- getMonotonicTime
  sats <- evaluate (forceAll (map readSat sats0))
  t1 <- getMonotonicTime
  let go !k !acc !errs
        | k >= steps = pure (acc, errs)
        | otherwise = do
            let (a, e) = sweep sats (jd0 + fromIntegral k * stepDays)
            _ <- evaluate a
            go (k + 1) (acc + a) (errs + e)
  (checksum, errors) <- go (0 :: Int) 0 (0 :: Int)
  t2 <- getMonotonicTime

  let n = length sats
      calls = n * steps
  printf "satellites %d, times %d, propagations %d\n" n steps calls
  printf "init        %10.3f ms  (%.3f us per satellite, includes parsing)\n" ((t1 - t0) * 1e3) ((t1 - t0) * 1e6 / fromIntegral n)
  printf "propagate   %10.3f ms  (%.1f ns per call, %.2f million calls/s)\n"
    ((t2 - t1) * 1e3) ((t2 - t1) * 1e9 / fromIntegral calls) (fromIntegral calls / (t2 - t1) / 1e6)
  printf "checksum    %.6f km, errors %d\n" checksum errors
  where
    forceAll xs = foldr seq () xs `seq` xs
