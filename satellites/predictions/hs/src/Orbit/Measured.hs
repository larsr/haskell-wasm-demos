-- | Densities measured on board, from src/thin_density.sh.
module Orbit.Measured (Point (..), readMeasured) where

import Orbit.Parse (table)
import Orbit.Place
import Orbit.Sun (sunOverEarth)
import Orbit.Vec
import Orbit.Weather

data Point = Point
  { when' :: !Moment
  , place :: !Place
  , sunThere :: !V3 -- ^ unit vector, Earth-fixed
  , rho :: !Double -- ^ kg/m³
  }

-- | Arguments: weather, first day and the day after the last (MJD), and n to
-- keep one point in n. Days whose F10.7 is spoilt by a flare are left out.
readMeasured :: Weather -> Double -> Double -> Int -> FilePath -> IO [Point]
readMeasured w first end n file = do
  rows <- table file
  pure [ p | (k, r@(t : _)) <- zip [0 :: Int ..] rows, k `mod` n == 0, t >= first, t < end
           , Just p <- [point r]
           , let m = when' p, all (< 2 * fluxMean w m) [fluxYesterday w m, fluxNow w m] ]
  where
    point row = case row of
      [t, lon, lat, h, _, d] ->
        let day = floor t
            m = Moment day ((t - fromIntegral day) * 86400) -- GPS time, at most 18 s ahead of UTC
        in Just (Point m (Place (rad lat) (rad lon) h) (sunOverEarth m) d)
      _ -> Nothing
    rad = (* (pi / 180))
