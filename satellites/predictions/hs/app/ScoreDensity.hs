-- | How well the density models agree with densities measured on board.
--
-- Usage: score-density WEATHER SOLFSMY DTCFILE FIRST LAST EVERY FILE
--
-- bias      how much the model's typical density is off
-- scatter   standard deviation of ln(model / measured), point by point
-- change    standard deviation of the error in the change of the daily mean
--           from one day to the next. A prediction begins by fitting the drag
--           coefficient to the day before, which takes away any constant
--           error, so this one matters the most
-- storms    the same, over the days with Ap >= 48 only
module Main (main) where

import Control.Monad (forM_)
import qualified Data.Map.Strict as M
import Predictions.Atmosphere
import Predictions.Measured
import Geometry.Ellipsoid
import Predictions.SolarIndices (readSolarIndices)
import Geometry.Vector
import Predictions.Weather
import System.Environment (getArgs)
import Time (Day, UtcTime (..), fromModifiedJulianDay, modifiedJulianDay)
import Text.Printf (printf)

main :: IO ()
main = do
  args <- getArgs
  case args of
    [sw, sol, dtc, first, end, every, file] -> do
      w <- readWeather sw
      s <- readSolarIndices sol dtc
      points <- readMeasured w (day first) (day end) (read every) file
      printf "%d points\n%-8s %8s %8s %8s %8s\n" (length points) "" "bias" "scatter" "change" "storms"
      forM_ (models w s) $ \(name, model) -> do
        let pairs = [ (p, model (hereOf p)) | p <- points ]
            logs = [ log (m / rho p) | (p, m) <- pairs ]
            byDay = M.fromListWith (\(a, b, n) (c, d, k) -> (a + c, b + d, n + k))
                      [ (modifiedJulianDay (utcDay (when' p)), (m, rho p, 1 :: Int)) | (p, m) <- pairs ]
            most = maximum [ n | (_, _, n) <- M.elems byDay ]
            off = M.map (\(m, r, _) -> log (m / r)) (M.filter (\(_, _, n) -> 10 * n >= 9 * most) byDay)
            changes = [ (d, b - a) | (d, b) <- M.toList off, Just a <- [M.lookup (d - 1) off] ]
            stormy = [ c | (d, c) <- changes, apDay d >= 48 ]
            apDay d = case apHistory w (UtcTime (fromModifiedJulianDay d) 43200) of { a : _ -> a; [] -> 0 }
        printf "%-8s %+7.0f%% %8.3f %8.3f %8.3f (%d of %d days)\n" name (100 * (exp (mean logs) - 1)) (spread logs)
          (rms (map snd changes)) (rms stormy) (length stormy) (length changes)
    _ -> putStrLn "usage: score-density WEATHER SOLFSMY DTCFILE FIRST LAST EVERY FILE"
  where
    mean xs = sum xs / fromIntegral (length xs) :: Double
    rms xs = sqrt (mean (map (^ (2 :: Int)) xs))
    spread xs = let m = mean xs in rms (map (subtract m) xs)

hereOf :: Point -> Here
hereOf p = Here (when' p) (place p) (V3 (cos b * cos l) (cos b * sin l) (sin b)) (sunThere p)
  where Place b l _ = place p -- for the position only the longitude is used

-- | A day given as its modified Julian day number.
day :: String -> Day
day = fromModifiedJulianDay . read
