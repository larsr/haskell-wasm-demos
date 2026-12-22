-- | How active the Sun is, and how strong the magnetic storms are, as the
-- JB2008 density model wants to know it.
--
-- The thin air at satellite heights is heated by the Sun's extreme
-- ultraviolet light and X-rays, which do not reach the ground. Four
-- indices stand in for them. Each is scaled to the units of the first, so
-- that all run from about 65 (quiet Sun) to 300 (very active):
--
-- * F10: radio noise at 10.7 cm, measured on the ground since 1947. It
--   heats nothing itself, but rises and falls with the light that does.
-- * S10: extreme ultraviolet, 26-34 nm, absorbed by atomic oxygen high up.
-- * M10: middle ultraviolet near 280 nm (the magnesium line), standing in
--   for the light near 160 nm that oxygen molecules absorb lower down.
-- * Y10: X-rays (0.1-0.8 nm) and the Lyman-alpha line of hydrogen
--   (121 nm), absorbed lowest, at 85-100 km.
--
-- Each comes as a daily value, and as a mean over the 81 days (three turns
-- of the Sun) around that day.
--
-- The air answers late: heat put in lower down takes time to reach the
-- satellites. So the model takes F10 and S10 from 1 day ago, M10 from 2
-- days ago and Y10 from 5 days ago, lags found by fitting measured drag.
--
-- Magnetic storms also heat the air. That is given as dTc, the rise in
-- temperature (K) they cause, worked out from the Dst index (how much the
-- storm weakens the Earth's field at the equator), or from ap outside
-- storms. No lag is applied to it.
--
-- The files are SOLFSMY.TXT and DTCFILE.TXT from Space Environment
-- Technologies (W. K. Tobiska, B. R. Bowman et al.),
-- https://sol.spacenvironment.net/JB2008/indices/. Files in the same format
-- may hold a forecast.
--
-- Lags and interpolation follow Orekit's JB2008SpaceEnvironmentData,
-- SOLFSMYDataLoader and DtcDataLoader (L. Aucouturier; CS GROUP, Apache 2.0).
-- Orekit draws straight lines from noon to noon, while the header of
-- SOLFSMY.TXT says to hold each value for its whole calendar day.
module Predictions.SolarIndices
  ( Indices (..)
  , SolarIndices, readSolarIndices, indicesAt, firstAndLastDay
  ) where

import Data.Array (Array)
import Data.Array.Unboxed (UArray, bounds, listArray, (!))
import Data.List (transpose)
import Table.Text (table)
import Time (Date (..), UtcTime (..), dayOf, modifiedJulianDay)

-- | What the model takes in for one moment, with the lags already applied.
-- "Mean" is the 81-day mean. Orekit writes F10B for f10Mean, XM10 for m10,
-- and DSTDTC for dTc.
data Indices = Indices
  { f10, f10Mean :: !Double -- ^ 1 day ago
  , s10, s10Mean :: !Double -- ^ 1 day ago
  , m10, m10Mean :: !Double -- ^ 2 days ago
  , y10, y10Mean :: !Double -- ^ 5 days ago
  , dTc :: !Double -- ^ K, now
  } deriving (Eq, Show)

-- | The contents of the two files.
data SolarIndices = SolarIndices
  { daily :: !(Array Int Series)
    -- ^ the 8 columns of SOLFSMY.TXT, one value per day, for noon UTC
  , hourly :: !Series
    -- ^ dTc, one value per hour, for the start of the hour
  , firstAndLastDay :: !(Int, Int)
    -- ^ The modified Julian days covered by SOLFSMY.TXT. With the
    -- lags, moments from noon five days after the first until noon on the
    -- last need nothing from outside the files.
  }

-- | Values at equal steps, and the number of the first step.
data Series = Series !Int !(UArray Int Double)

-- | Between step k and the next, a fraction u of the way. Beyond the ends
-- the nearest value is held, as in "Numerics.Samples"; Orekit refuses to
-- answer there.
between :: Series -> Int -> Double -> Double
between (Series first values) k u = at k * (1 - u) + at (k + 1) * u
  where
    at i = values ! max 0 (min end (i - first))
    end = snd (bounds values)

-- | The indices at a moment.
--
-- Days here are calendar days. Orekit counts them as 86400 s each, and so is
-- a second off for moments up to 6 days after a leap second, and for dTc in
-- all of July-December 2015 (it counts the days from January 1st, and that
-- year had a leap second in June). In our reference that moves the solar
-- indices by up to 0.0002 and dTc by up to 0.02 K. There has been no leap second since 2016.
indicesAt :: SolarIndices -> UtcTime -> Indices
indicesAt s (UtcTime d sec) = Indices
  { f10 = lagged 1 0, f10Mean = lagged 1 1
  , s10 = lagged 1 2, s10Mean = lagged 1 3
  , m10 = lagged 2 4, m10Mean = lagged 2 5
  , y10 = lagged 5 6, y10Mean = lagged 5 7
  , dTc = between (hourly s) (24 * day + hour) (sec / 3600 - fromIntegral hour)
  }
  where
    lagged days column = between (daily s ! column) (noon - days) sinceNoon
    -- the day whose noon was the last one, and the days passed since
    (noon, sinceNoon)
      | sec < 43200 = (day - 1, sec / 86400 + 0.5)
      | otherwise = (day, sec / 86400 - 0.5)
    hour = floor (sec / 3600) :: Int
    day = modifiedJulianDay d

-- | Arguments: the paths of SOLFSMY.TXT and DTCFILE.TXT (described in
-- 'Predictions.Datasets.solarIndices' and 'Predictions.Datasets.stormTemperature').
readSolarIndices :: FilePath -> FilePath -> IO SolarIndices
readSolarIndices solarPath stormPath = do
  -- "YYYY DDD JulianDay F10 F81c S10 S81c M10 M81c Y10 Y81c Ssrc", after
  -- comment lines, whose "#" is read as year 0
  solar <- table solarPath
  (solarDay, solarRows) <- consecutive solarPath 8
    [ (dayNumber y d, values) | y : d : _julian : values <- solar, y > 0 ]
  -- "DTC YYYY DDD" and 24 hourly values
  storm <- table stormPath
  (stormDay, stormRows) <- consecutive stormPath 24
    [ (dayNumber y d, values) | _dtc : y : d : values <- storm ]
  let columns = listArray (0, 7) (map (series solarDay) (transpose solarRows))
  pure SolarIndices
    { daily = columns
    , hourly = series (24 * stormDay) (concat stormRows)
    , firstAndLastDay = (solarDay, solarDay + length solarRows - 1)
    }
  where
    series first xs = Series first (listArray (0, length xs - 1) xs)

-- | Check that the rows follow day by day, as a lookup by position needs,
-- and cut them to the given width. Gives the first day and the rows.
consecutive :: FilePath -> Int -> [(Int, [Double])] -> IO (Int, [[Double]])
consecutive path width rows = case rows of
  [] -> bad "no data"
  (first, _) : _
    | d : _ <- [ d | (d, expected) <- zip (map fst rows) [first ..], d /= expected ] ->
        bad ("a day is missing or repeated before MJD " ++ show d)
    | d : _ <- [ d | (d, values) <- rows, length values < width ] ->
        bad ("too few values for MJD " ++ show d)
    | otherwise -> pure (first, map (take width . snd) rows)
  where bad why = ioError (userError (path ++ ": " ++ why))

-- | The modified Julian day of a year and a day in it (1 for January 1st).
dayNumber :: Double -> Double -> Int
dayNumber y d = modifiedJulianDay (dayOf (Date (round y) 1 1)) - 1 + round d
