-- | When and where, in the terms the air-density models use: calendar
-- time, and latitude, longitude and height above the Earth's ellipsoid.
module Orbit.Place
  ( Moment (..), momentTT, dayOfYear, yearOf
  , Place (..), geodetic
  ) where

import Orbit.Vec

-- | A time in UTC: the modified Julian day and the seconds into it.
data Moment = Moment { mjd :: !Int, second :: !Double }
  deriving (Eq, Show)

-- | From TT seconds since J2000. TT is ahead of UTC by 32.184 s and the
-- leap seconds, which are 37 since 2017.
momentTT :: Double -> Moment
momentTT tt = Moment day (s - 86400 * fromIntegral (day - 51544))
  where
    s = tt - 69.184 + 43200 -- seconds since 2000-01-01 00:00 UTC
    day = 51544 + floor (s / 86400)

-- | The year, and the day of the year (1 for January 1st).
yearOf, dayOfYear :: Moment -> Int
yearOf = fst . yearDay
dayOfYear = snd . yearDay

yearDay :: Moment -> (Int, Int)
yearDay (Moment day _) = head' [ (y, day - start y + 1) | y <- [guess + 1, guess ..], start y <= day ]
  where
    guess = 1858 + (day + 320) `div` 366
    start y = 365 * (y - 1859) + leaps (y - 1) - leaps 1858 + 45 -- MJD of January 1st
    leaps y = y `div` 4 - y `div` 100 + y `div` 400
    head' = foldr const (0, 0)

-- | Geodetic latitude and longitude (radians) and height (m).
data Place = Place { latitude, longitude, height :: !Double }
  deriving Show

-- | Above an ellipsoid with equatorial radius a and flattening f, from an
-- Earth-fixed position (m). Repeats Bowring's formula, which settles to
-- below a millimetre within a few rounds.
geodetic :: Double -> Double -> V3 -> Place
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
