{-# LANGUAGE ViewPatterns #-}

-- | Checks our JB2008 density, and the solar and storm indices it uses,
-- against Orekit's.
--
-- Usage: check-jb2008 REFERENCE SOLFSMY.TXT DTCFILE.TXT
-- (the reference is orekit.txt from src/export_density.py)
module Main (main) where

import Control.Exception (evaluate)
import Control.Monad (forM_, unless)
import Data.List (partition, sort)
import Predictions.Density.Jb2008
import Table.Text (table)
import Geometry.Ellipsoid (Place (..), geodetic)
import Time (UtcTime (..), fromModifiedJulianDay, modifiedJulianDay)
import Predictions.SolarIndices
import Geometry.Vector (V3 (..))
import System.CPUTime (getCPUTime)
import System.Environment (getArgs)
import Text.Printf (printf)

-- | One line of the reference: the input with Orekit's indices, and
-- Orekit's density.
data Point = Point { input :: Input, expected :: Double }

point :: [Double] -> Maybe Point
point row = case row of
  day : sec : x : y : z : sx : sy : sz : _lat : _lon : _h : _msis : _dtm : rho : rest
    | [a, b, c, d, e, f, g, h, i] <- drop 13 rest ->
        let sun = onEarth (V3 sx sy sz)
        in Just (Point (Input (UtcTime (fromModifiedJulianDay (round day)) sec) (onEarth (V3 x y z)) (longitude sun) (latitude sun)
                              (Indices a b c d e f g h i)) rho)
  _ -> Nothing
  where onEarth = geodetic 6378136.6 (1 / 298.25642) -- the IERS 2010 ellipsoid

main :: IO ()
main = do
  args <- getArgs
  case args of
    [reference, solar, storm] -> do
      rows <- table reference
      ours <- readSolarIndices solar storm
      let points = [ p | Just p <- map point rows ]
          (leap, plain) = partition (leapShifted . moment . input) points
          withOurs p = p { input = (input p) { indices = indicesAt ours (moment (input p)) } }
          groups = [("", plain), (" where Orekit is a second off after a leap second", leap)]
      printf "%d points read, of %d lines\n" (length points) (length rows)
      forM_ groups $ \(which, ps) -> unless (null ps) $ do
        printf "\n%d points%s\n" (length ps) which
        putStrLn "  largest difference in each index:"
        forM_ columns $ \(name, get) ->
          printf "    %-8s %.1e\n" name
            (maximum [ abs (get (indices (input (withOurs p))) - get (indices (input p))) | p <- ps ])
        densities "Orekit's indices" ps
        densities "our indices" (map withOurs ps)
      timing points
    _ -> putStrLn "usage: check-jb2008 REFERENCE SOLFSMY.TXT DTCFILE.TXT"

columns :: [(String, Indices -> Double)]
columns =
  [ ("F10", f10), ("F10 mean", f10Mean), ("S10", s10), ("S10 mean", s10Mean)
  , ("M10", m10), ("M10 mean", m10Mean), ("Y10", y10), ("Y10 mean", y10Mean), ("dTc", dTc) ]

-- | Where Orekit's days of 86400 s miss a leap second (see 'indicesAt'). In
-- the years of the reference these came at the ends of MJD 57203 (June 2015)
-- and 57753 (December 2016).
leapShifted :: UtcTime -> Bool
leapShifted (UtcTime (modifiedJulianDay -> day) _) = (day >= 57203 && day <= 57387) || (day >= 57753 && day <= 57759)

-- | Relative differences in density, by height.
densities :: String -> [Point] -> IO ()
densities which ps = do
  printf "  density with %s:\n    height km   points   largest    median\n" which
  forM_ (zip edges (drop 1 edges)) $ \(lo, hi) -> do
    let errs = sort [ abs (density (input p) / expected p - 1)
                    | p <- ps, let h = height (place (input p)) / 1000, h >= lo, h < hi ]
        n = length errs
    unless (n == 0) $
      printf "    %4.0f-%4.0f %8d   %.1e   %.1e\n" lo hi n (last' errs) (last' (take (n `div` 2 + 1) errs))
  where
    edges = [90, 105, 120, 200, 240, 300, 500, 600, 800, 1000, 1500, 2000, 3000] :: [Double]
    last' = foldl (\_ x -> x) 0

timing :: [Point] -> IO ()
timing ps = do
  start <- getCPUTime
  _ <- evaluate (sum [ density (nudged k (input p)) | k <- [1 .. rounds], p <- ps ])
  end <- getCPUTime
  printf "\n%.1f microseconds per density\n"
    (fromIntegral (end - start) / 1e6 / (rounds * fromIntegral (length ps)) :: Double)
  where
    rounds = 20 :: Double
    nudged k i = i { sunLatitude = sunLatitude i + 1e-9 * k } -- so no answer can be reused
