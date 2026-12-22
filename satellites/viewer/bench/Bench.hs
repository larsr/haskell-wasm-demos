{-# LANGUAGE BangPatterns #-}
-- | Speed of Sgp4.hs: sets up every satellite in an elements file (see
-- elements.mjs), then moves all of them to a series of times.
--
-- Usage: Bench ELEMENTS JD0 STEPS STEP_MINUTES
--
-- Prints the time for setting up (not counting reading the file) and for
-- propagating, and a checksum (the sum of all x + y + z) so that the work
-- cannot be skipped and results can be compared between implementations.
-- With DUMP set in the environment it prints each satellite's position at
-- JD0 instead, to 17 digits, for comparing implementations one by one.
module Main (main) where

import Control.Exception (evaluate)
import Data.List (foldl')
import GHC.Clock (getMonotonicTime)
import Space.Sgp4
import System.Environment (getArgs, lookupEnv)
import Text.Printf (printf)

data Sat = Sat !Satrec !Double -- the satellite and its epoch's Julian date

-- | The catalogue number and the nine numbers of one line.
parse :: String -> (String, [Double])
parse line = case words line of
  norad : numbers@[_, _, _, _, _, _, _, _, _] -> (norad, map read numbers)
  _ -> error ("bad line: " ++ line)

setUp :: [Double] -> Sat
setUp [year, days, bstar0, ecc, argp, incl, ma, n, node] =
  let (el, jd) = fromOmm (round year) days bstar0 ecc argp incl ma n node
   in Sat (sgp4init Improved el) jd
setUp _ = error "nine numbers expected"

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
  parsed <- map parse . lines <$> readFile file
  _ <- evaluate (forceAll (map (sum . snd) parsed))

  t0 <- getMonotonicTime
  sats <- evaluate (forceAll (map (setUp . snd) parsed))
  t1 <- getMonotonicTime
  dump <- lookupEnv "DUMP"
  case dump of
    Just _ -> mapM_ (\((norad, _), Sat s epochJd) -> putStrLn (sgp4 s ((jd0 - epochJd) * 1440.0) (const (norad ++ " err"))
                (\x y z _ _ _ -> printf "%s 0 %.17g %.17g %.17g" norad x y z))) (zip parsed sats)
    Nothing -> measure sats jd0 steps stepDays t0 t1
  where
    forceAll xs = foldr seq () xs `seq` xs

measure :: [Sat] -> Double -> Int -> Double -> Double -> Double -> IO ()
measure sats jd0 steps stepDays t0 t1 = do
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
  printf "init        %10.3f ms  (%.3f us per satellite)\n" ((t1 - t0) * 1e3) ((t1 - t0) * 1e6 / fromIntegral n)
  printf "propagate   %10.3f ms  (%.1f ns per call, %.2f million calls/s)\n"
    ((t2 - t1) * 1e3) ((t2 - t1) * 1e9 / fromIntegral calls) (fromIntegral calls / (t2 - t1) / 1e6)
  printf "checksum    %.6f km, errors %d\n" checksum errors
