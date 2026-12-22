-- | Checks our space weather and DTM2000 against Orekit's.
--
-- Usage: check-dtm REFERENCE WEATHER
--   (check/density/orekit.txt from src/export_density.py, data/sw/SW-observed.txt)
module Main (main) where

import Control.Exception (evaluate)
import Control.Monad (forM_)
import Data.List (partition, sort, transpose)
import Predictions.Density.Dtm
import Table.Text (table)
import Geometry.Ellipsoid
import Geometry.Vector (V3 (..))
import Predictions.Weather
import System.CPUTime (getCPUTime)
import System.Environment (getArgs)
import Time (UtcTime (..), dayOfYear, fromModifiedJulianDay, modifiedJulianDay)
import Text.Printf (printf)

-- | One line of the reference: where and when, and Orekit's answers.
data Point = Point
  { moment :: UtcTime
  , position, sunAt :: V3 Double
  , at :: Place
  , rho :: Double
  , weather :: [Double] -- ^ in the order of 'ours'
  }

point :: [Double] -> Point
point (d : s : x : y : z : sx : sy : sz : lat : lon : h : _msis : dtm : _jb : rest) =
  Point (UtcTime (fromModifiedJulianDay (round d)) s) (V3 x y z) (V3 sx sy sz) (Place lat lon h) dtm (take 13 rest)
point _ = error "the reference has too few columns"

names :: [String]
names = ["F10.7 day before", "F10.7 81-day mean"]
     ++ [ "ap " ++ n | n <- ["day", "now", "-3 h", "-6 h", "-9 h", "-12..33 h", "-36..57 h"] ]
     ++ ["F10.7 now", "F10.7 mean (DTM)", "Kp now", "Kp day"]

ours :: Weather -> UtcTime -> [Double]
ours w m = [fluxYesterday w m, fluxMean w m] ++ apHistory w m ++ [fluxNow w m, fluxMean w m, kpNow w m, kpToday w m]

main :: IO ()
main = do
  args <- getArgs
  case args of
    [reference, sw] -> do
      points <- map point <$> table reference
      w <- timed "Reading the weather file" 1e3 "ms" 1 (readWeather sw >>= \w -> w <$ evaluate (covers w))
      -- Orekit spreads the step between two days' F10.7 over 86401 s when there
      -- is a leap second, and we do not (see 'between' in Predictions.Weather)
      let (leap, normal) = partition ((`elem` [57203, 57753]) . modifiedJulianDay . utcDay . moment) points
          given p = case drop 9 (weather p) of
            [f, fm, k, kd] -> Input (dayOfYear (utcDay (moment p))) (at p) (localTime (sunAt p) (position p)) f fm k kd
            _ -> error "the reference has too few columns"
          own p = input w (moment p) (at p) (localTime (sunAt p) (position p))
          placed p = (own p) { place = geodetic 6378136.6 (1 / 298.25642) (position p) } -- IERS 2010
      compareWeather "all days but those with a leap second" w normal
      compareWeather "2015-06-30 and 2016-12-31, with a leap second" w leap
      compareDensity "Orekit's inputs" given points
      compareDensity "our weather" own normal
      compareDensity "our weather, on days with a leap second" own leap
      compareDensity "our weather and our latitude, longitude, height" placed normal
      putStrLn ""
      let rounds = 100
          calls = rounds * length points
          total f = evaluate (sum [ f (raise k p) | k <- [1 .. rounds], p <- points ])
          -- a new height each round, so that nothing can be reused
          raise k p = p { at = (at p) { height = height (at p) + fromIntegral k } }
      _ <- timed "Density, inputs given" 1e6 "µs per call" calls (total (density . given))
      _ <- timed "Density with weather lookup" 1e6 "µs per call" calls (total (density . own))
      pure ()
    _ -> putStrLn "usage: check-dtm REFERENCE WEATHER"

-- | The largest difference in each weather quantity.
compareWeather :: String -> Weather -> [Point] -> IO ()
compareWeather _ _ [] = pure ()
compareWeather title w points = do
  printf "\nWeather, %s (%d points):\n  %-20s %9s\n" title (length points) "" "largest"
  forM_ (zip names (transpose differences)) $ \(n, ds) -> printf "  %-20s %9.1e\n" n (maximum ds)
  where
    differences = [ [ abs (a - b) | (a, b) <- zip (ours w (moment p)) (weather p) ] | p <- points ]

-- | Relative differences in density, by height.
compareDensity :: String -> (Point -> Input) -> [Point] -> IO ()
compareDensity _ _ [] = pure ()
compareDensity title toInput points = do
  printf "\nDensity with %s:\n  %-14s %6s %9s %9s\n" title "height (km)" "points" "largest" "median"
  forM_ (zip bands (drop 1 bands) ++ [(120, 1400)]) $ \(lo, hi) -> do
    let ds = sort [ abs (density (toInput p) / rho p - 1)
                  | p <- points, let h = height (at p) / 1000, lo <= h, h < hi ]
    case drop (length ds `div` 2) ds of
      median : _ -> printf "  %4.0f to %-6.0f %6d %9.1e %9.1e\n" lo hi (length ds) (maximum ds) median
      [] -> pure ()
  where
    bands = [120, 200, 300, 400, 500, 600, 800, 1000, 1400] :: [Double]

-- | Run, and print the time per call in the given unit.
timed :: String -> Double -> String -> Int -> IO a -> IO a
timed what scale unit calls act = do
  start <- getCPUTime
  r <- act
  end <- getCPUTime
  printf "%s: %.2f %s\n" what (fromIntegral (end - start) * 1e-12 * scale / fromIntegral calls) unit
  pure r
