-- | Fits the coefficients of our own density model to measured densities.
--
-- Usage: fit-density WEATHER FIRST LAST EVERY FILE...
--   Uses every EVERY-th point with FIRST <= MJD < LAST.
module Main (main) where

import Predictions.Density.Simple
import Numerics.Fit (gaussNewton)
import Predictions.Measured
import Predictions.Weather (readWeather)
import System.Environment (getArgs)
import Text.Printf (printf)
import Time (Day, fromModifiedJulianDay)

main :: IO ()
main = do
  args <- getArgs
  case args of
    sw : first : end : every : files -> do
      w <- readWeather sw
      points <- concat <$> mapM (readMeasured w (day first) (day end) (read every)) files
      let residuals c = [ log (density c (input c w (when' p) (place p) (sunThere p)) / rho p) | p <- points ]
          steps = [5, 0.05, 0.05, 0.05, 2, 0.005, 0.1, 0.05, 0.02, 0.05, 0.1, 0.01, 0.01, 0.01, 0.01, 0.5]
          rms rs = sqrt (sum (map (^ (2 :: Int)) rs) / fromIntegral (length rs)) :: Double
      printf "%d points\n" (length points)
      mapM_ (\c -> printf "rms of ln %.4f  %s\n" (rms (residuals c)) (show c)) (gaussNewton residuals steps guess)
    _ -> putStrLn "usage: fit-density WEATHER FIRST LAST EVERY FILE..."

-- | A day given as its modified Julian day number.
day :: String -> Day
day = fromModifiedJulianDay . read
