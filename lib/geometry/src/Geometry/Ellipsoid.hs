-- | Places over an ellipsoid (a flattened sphere, such as a planet): latitude,
-- longitude and height.
module Geometry.Ellipsoid
  ( Place (..), geodetic
  ) where

import Geometry.Vector

-- | Geodetic latitude and longitude (radians), and height in the unit of the
-- ellipsoid's radius.
data Place = Place { latitude, longitude, height :: !Double }
  deriving Show

-- | Above an ellipsoid with equatorial radius a and flattening f, from a
-- position in the ellipsoid's own frame (centre at the origin, axis along
-- z). Repeats Bowring's formula, which settles to about 1e-10 of the radius
-- within a few rounds.
geodetic :: Double -> Double -> V3 Double -> Place
geodetic a f (V3 x y z) = Place lat (atan2 y x) h
  where
    b = a * (1 - f)
    e2 = f * (2 - f)
    p = sqrt (x * x + y * y)
    ep2 = e2 / (1 - e2)
    step beta = let l = atan2 (z + ep2 * b * sin beta ^ (3 :: Int)) (p - e2 * a * cos beta ^ (3 :: Int))
                in (l, atan2 ((1 - f) * sin l) (cos l))
    (lat, _) = iterate (step . snd) (0, atan2 (a * z) (b * p)) !! 4
    n = a / sqrt (1 - e2 * sin lat ^ (2 :: Int))
    h = p * cos lat + z * sin lat - a * a / n
