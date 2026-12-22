{-# LANGUAGE OverloadedStrings #-}

-- | Space weather: how strongly the Sun heats the upper air, day by day.
--
-- Heated air swells, so at a given height it gets denser. Two things heat it:
--
-- * The Sun's extreme ultraviolet light. It does not reach the ground, so a
--   stand-in is used: F10.7, the Sun's radio noise at 10.7 cm, which comes
--   from much the same places on the Sun. It is measured once a day, in
--   units of 10⁻²² W/m²/Hz, and runs from about 65 (quiet Sun) to 300.
--
-- * Geomagnetic storms, when the solar wind shakes the Earth's magnetic
--   field and drives currents through the air near the poles. Kp says how
--   disturbed the field is, from 0 to 9 in steps of a third, for each three
--   hours of the day (UTC). Kp is a logarithmic scale; ap is the same thing
--   on a linear one, from 0 to 400, so ap is the one to average.
--
-- This follows Orekit's CssiSpaceWeatherData (Apache License 2.0, by Clément
-- Jonglez and Vincent Cucchietti), also where another choice would be more
-- natural; the comments say where. The file may hold measurements or a
-- forecast: the functions below cannot tell, and need not.
module Predictions.Weather
  ( Weather, readWeather, covers
    -- * Sunlight
  , fluxYesterday, fluxNow, fluxMean
    -- * Storms
  , kpNow, kpToday, apHistory, apFading
  ) where

import Data.Array (Array)
import qualified Data.Array as A
import Data.Array.Unboxed (UArray, listArray, (!))
import qualified Data.ByteString.Char8 as B
import Data.Char (isDigit)
import qualified Data.Map.Strict as M
import Table.Text (number)
import Time (Date (..), Day, UtcTime (..), dayOf, fromModifiedJulianDay, modifiedJulianDay)

-- | One line of the file.
data Row = Row
  { date :: !Int -- ^ modified Julian day
  , kps, aps :: !(UArray Int Double) -- ^ for each three hours, 0 to 7
  , kpMean, apMean :: !Double -- ^ over the day
  , flux :: !Double -- ^ F10.7 as observed, not scaled to a fixed distance from
                    --   the Sun: the air feels the light that arrives
  , flux81 :: !Double -- ^ its mean over the 81 days centred on this one
  }

-- | The file has three sections: measured days, predicted days, and then
-- predicted months, with one line for the first day of each month.
data Weather = Weather
  { days :: !(Array Int Row) -- ^ in order of time
  , indexOf :: !(UArray Int Int) -- ^ for each date, the last line at or before it
  , lastObserved :: !Int -- ^ date of the last measured day
  , lastDaily :: !Int -- ^ date of the last line before the monthly ones
  }

-- | Read CelesTrak's fixed-width text format (CSSI 1.2); the data set is
-- described in 'Predictions.Datasets.spaceWeather'.
readWeather :: FilePath -> IO Weather
readWeather path = do
  ls <- map (B.takeWhile (/= '\r')) . B.lines <$> B.readFile path
  let (observed, rest) = break (== "BEGIN DAILY_PREDICTED") ls
      (predicted, monthly) = break (== "BEGIN MONTHLY_FIT") rest
      section = map parseDay . filter isDay
      -- a date that comes twice counts the first time
      byDate = M.fromListWith (\_ first -> first) . map (\d -> (date d, d))
      byDay = byDate (section observed ++ section predicted)
      every = M.union byDay (byDate (section monthly))
      latest = maybe 0 fst . M.lookupMax
  case (M.lookupMin every, M.lookupMax every) of
    (Just (lo, _), Just (hi, _)) -> pure Weather
      { days = A.listArray (0, M.size every - 1) (M.elems every)
      , indexOf = listArray (lo, hi) (stretch (M.keys every ++ [hi + 1]))
      , lastObserved = latest (byDate (section observed))
      , lastDaily = latest byDay
      }
    _ -> error (path ++ ": no space weather in this file")
  where
    isDay l = B.length l == 130 && B.all isDigit (B.take 4 l)
    -- each line number, as often as there are days until the next line
    stretch ds = concat (zipWith3 (\i d next -> replicate (next - d) i) [0 ..] ds (drop 1 ds))

parseDay :: B.ByteString -> Row
parseDay l = Row
  { date = modifiedJulianDay (dayOf (Date (int 0 4) (int 5 2) (int 8 2)))
  , kps = eight [ kp (18 + 3 * i) 3 | i <- [0 .. 7] ]
  , kpMean = kp 42 4 / 8 -- the file gives the sum
  , aps = eight [ field (46 + 4 * i) 4 | i <- [0 .. 7] ]
  , apMean = field 78 4
  , flux = field 112 6
  , flux81 = field 118 6
  }
  where
    eight = listArray (0, 7)
    kp at width = 0.1 * field at width -- written as a whole number of tenths
    int at width = round (field at width)
    field at width = case B.words (B.take width (B.drop at l)) of
      [v] -> number v
      _ -> error ("space weather: a value is missing in " ++ B.unpack l)

-- | The first and the last day in the file. Outside them, the functions
-- below hold the nearest value they have.
covers :: Weather -> (Day, Day)
covers w = (fromModifiedJulianDay (date (days w A.! lo)), fromModifiedJulianDay (date (days w A.! hi)))
  where (lo, hi) = A.bounds (days w)

-- | The day number of a time, as the file's lines are found by.
mjd :: UtcTime -> Int
mjd = modifiedJulianDay . utcDay

second :: UtcTime -> Double
second = utcSecond

-- | F10.7 of the day before, for NRLMSISE-00: the air takes about a day to
-- respond to the light.
fluxYesterday :: Weather -> UtcTime -> Double
fluxYesterday w = daily flux w . ago 24

-- | F10.7 now, for DTM2000. Orekit draws a line from each day's value to the
-- next, as if it was measured at 0:00 UTC. It is measured around 20:00.
fluxNow :: Weather -> UtcTime -> Double
fluxNow = between flux

-- | F10.7 averaged over 81 days, three turns of the Sun, for both models.
-- The daily value jumps about as spots turn in and out of view; the mean
-- shows the level of the 11-year cycle. Half of the days are still to come,
-- so this is never fully known at the time.
fluxMean :: Weather -> UtcTime -> Double
fluxMean = daily flux81

-- | Kp of the current three hours, for DTM2000. The air responds late, and
-- Orekit's own description of this input asks for the value 3 hours (at the
-- poles) to 6 hours (at the equator) ago, but its code applies no delay.
--
-- Orekit turns to the day's mean already at 0:00 on the last measured day,
-- though that day's three-hour values are there, and 'apHistory' uses them.
kpNow :: Weather -> UtcTime -> Double
kpNow w m
  | m `notAfter` lastObserved w = kps (fst (around w m)) ! threeHours m
  | otherwise = kpToday w m

-- | Mean Kp, for DTM2000, which asks for the last 24 hours. Orekit gives the
-- calendar day instead, so at 0:00 all of it is still to come.
kpToday :: Weather -> UtcTime -> Double
kpToday = daily kpMean

-- | The seven ap values of NRLMSISE-00. A storm's heat spreads from the poles
-- and fades over days, so the model wants to know the last two and a half:
--
-- 1. the day's mean
-- 2. the current three hours
-- 3. to 5. the same 3, 6 and 9 hours ago
-- 6. the mean of the eight values from 12 to 33 hours ago
-- 7. the mean of the eight values from 36 to 57 hours ago
apHistory :: Weather -> UtcTime -> [Double]
apHistory w m = daily apMean w m : map (apAt w) [m, ago 3 m, ago 6 m, ago 9 m] ++ map (apRunning w) [ago 12 m, ago 36 m]

-- | The last three days' ap, the older the less it counts: each value has
-- the weight exp(-age / tau). The argument tau is in hours. This is for our
-- own model, see "Predictions.Density.Simple".
apFading :: Double -> Weather -> UtcTime -> Double
apFading tau w m = sum (zipWith (*) weights [ apAt w (ago h m) | h <- ages ]) / sum weights
  where
    ages = [0, 3 .. 69]
    weights = [ exp (-h / tau) | h <- ages ]

apAt :: Weather -> UtcTime -> Double
apAt w m
  | mjd m <= lastObserved w = aps (fst (around w m)) ! threeHours m
  | otherwise = daily apMean w m -- a forecast has one value per day

-- | Mean of the eight three-hour values up to now.
apRunning :: Weather -> UtcTime -> Double
apRunning w m
  | m `notAfter` lastDaily w = sum [ apAt w (ago h m) | h <- [0, 3 .. 21] ] / 8
  | otherwise = daily apMean w m

-- | A value that belongs to a whole day. Among the monthly lines, on the
-- line between two of them.
daily :: (Row -> Double) -> Weather -> UtcTime -> Double
daily value w m
  | m `notAfter` lastDaily w = value (fst (around w m))
  | otherwise = between value w m

-- | On the straight line between the values before and after. (A day with a
-- leap second is treated as 86400 s, so on those days, the last of which was
-- 2016-12-31, Orekit's F10.7 differs by up to one part in 86400 of the step
-- to the next day.)
between :: (Row -> Double) -> Weather -> UtcTime -> Double
between value w m = (1 - u) * value a + u * value b
  where
    (a, b) = around w m
    since d = fromIntegral (mjd m - date d) + second m / 86400
    u = max 0 (min 1 (since a / fromIntegral (max 1 (date b - date a))))

-- | The lines before and after a moment.
around :: Weather -> UtcTime -> (Row, Row)
around w m = (days w A.! i, days w A.! min (i + 1) final)
  where
    (_, final) = A.bounds (days w)
    (lo, hi) = (date (days w A.! 0), date (days w A.! final))
    i = indexOf w ! max lo (min hi (mjd m))

-- | Is this at or before 0:00 on the date?
notAfter :: UtcTime -> Int -> Bool
notAfter m day = mjd m < day || (mjd m == day && second m <= 0)

-- | Which three hours of the day, 0 to 7.
threeHours :: UtcTime -> Int
threeHours m = max 0 (min 7 (floor (second m / 10800)))

-- | So many hours earlier. (Not exact across a leap second.)
ago :: Double -> UtcTime -> UtcTime
ago h m = UtcTime (fromModifiedJulianDay (mjd m + k)) (t - 86400 * fromIntegral k)
  where
    t = second m - 3600 * h
    k = floor (t / 86400)
