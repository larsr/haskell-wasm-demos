-- | Time: instants, durations, the calendar, and the time scales clocks are
-- kept in (UTC, TAI, TT, GPS).
--
-- An 'Instant' is a moment, whatever it is called on one clock or another; a
-- 'Duration' is a length of time. They are different types, so a duration
-- cannot be used where a moment is meant, and both are different from a
-- plain number. The numbers that clocks and files use (days, Julian dates,
-- seconds since some start) only appear at the edges, in the conversions
-- below, which say in their names what they mean.
module Time
  ( -- * Durations
    Duration
  , seconds, minutes, hours, days
  , inSeconds, inMinutes, inDays
    -- * Instants
  , Instant
  , later, earlier, between
    -- * The calendar
  , Day, Date (..)
  , dayOf, dateOf, nextDay, addDays, daysFrom
  , isLeapYear, dayOfYear
  , modifiedJulianDay, fromModifiedJulianDay
    -- * UTC
  , UtcTime (..)
  , fromUtc, toUtc
    -- * Other time scales
  , fromTT, toTT
  , fromGpsDay
  , ttMinusUtc
    -- * Counts used elsewhere
  , julianDateUtc, fromJulianDateUtc
  , fromUnixMilliseconds, toUnixMilliseconds
  ) where

--------------------------------------------------------------------------------
-- Durations

-- | A length of time, in seconds inside.
newtype Duration = Duration Double
  deriving (Eq, Ord, Show)

seconds, minutes, hours, days :: Double -> Duration
seconds = Duration
minutes m = Duration (60 * m)
hours h = Duration (3600 * h)
days d = Duration (86400 * d)

inSeconds, inMinutes, inDays :: Duration -> Double
inSeconds (Duration s) = s
inMinutes (Duration s) = s / 60
inDays (Duration s) = s / 86400

--------------------------------------------------------------------------------
-- Instants

-- | A moment. Inside, it is the number of seconds of Terrestrial Time (TT)
-- since 2000-01-01 12:00 TT (J2000), which runs evenly, without leap seconds.
newtype Instant = Instant Double
  deriving (Eq, Ord, Show)

-- | So much later, or earlier.
later, earlier :: Duration -> Instant -> Instant
later (Duration d) (Instant t) = Instant (t + d)
earlier (Duration d) (Instant t) = Instant (t - d)

-- | How long from the first instant to the second.
between :: Instant -> Instant -> Duration
between (Instant a) (Instant b) = Duration (b - a)

--------------------------------------------------------------------------------
-- The calendar

-- | A calendar day, the same on every clock. Inside, its modified Julian
-- day number: days since 1858-11-17.
newtype Day = Day Int
  deriving (Eq, Ord, Show)

-- | A day as year, month (1-12) and day of the month (1-31), in the
-- Gregorian calendar.
data Date = Date { year, month, dayOfMonth :: !Int }
  deriving (Eq, Ord, Show)

-- | Every fourth year, but not whole centuries, except every fourth century:
-- 1900 and 2100 are not leap years, 2000 is.
isLeapYear :: Int -> Bool
isLeapYear y = y `mod` 4 == 0 && (y `mod` 100 /= 0 || y `mod` 400 == 0)

-- | The day of a date.
dayOf :: Date -> Day
dayOf (Date y m d) = Day (d + (153 * m' + 2) `div` 5 + 365 * y' + leapYearsUpTo y' - 678882)
  where -- count years from March, so that a leap day comes last
    y' = if m > 2 then y else y - 1
    m' = (m + 9) `mod` 12

-- | How many leap years there are from year 1 up to and including year y.
leapYearsUpTo :: Int -> Int
leapYearsUpTo y = y `div` 4 - y `div` 100 + y `div` 400

-- | The date of a day.
dateOf :: Day -> Date
dateOf (Day n) = Date (y + if m' >= 10 then 1 else 0) (if m' >= 10 then m' - 9 else m' + 3) d
  where -- the reverse of 'dayOf', with years that begin in March
    z = n + 678881 -- days since 0000-03-01
    era = z `div` 146097
    doe = z - era * 146097
    yoe = (doe - doe `div` 1460 + doe `div` 36524 - doe `div` 146096) `div` 365
    y = yoe + era * 400
    doy = doe - (365 * yoe + yoe `div` 4 - yoe `div` 100)
    m' = (5 * doy + 2) `div` 153
    d = doy - (153 * m' + 2) `div` 5 + 1

nextDay :: Day -> Day
nextDay = addDays 1

addDays :: Int -> Day -> Day
addDays k (Day n) = Day (n + k)

-- | How many days from the first day to the second.
daysFrom :: Day -> Day -> Int
daysFrom (Day a) (Day b) = b - a

-- | The day of the year, 1 for January 1st.
dayOfYear :: Day -> Int
dayOfYear day = daysFrom (dayOf (Date (year (dateOf day)) 1 1)) day + 1

-- | The modified Julian day number, as many files give days.
modifiedJulianDay :: Day -> Int
modifiedJulianDay (Day n) = n

fromModifiedJulianDay :: Int -> Day
fromModifiedJulianDay = Day

--------------------------------------------------------------------------------
-- UTC

-- | A time as UTC writes it: a day, and the seconds since midnight (up to
-- 86401 on a day that ends with a leap second).
data UtcTime = UtcTime { utcDay :: !Day, utcSecond :: !Double }
  deriving (Eq, Show)

-- | TT minus UTC from each day on: TAI minus UTC, which grows by one second
-- at each leap second, plus 32.184 s. Written out, rather than added up, so
-- that the numbers are exactly those written here. From 1972, when UTC took
-- its present form; the last leap second was at the end of 2016.
leaps :: [(Int, Double)] -- ^ newest first: MJD, TT - UTC in seconds
leaps =
  [ (57754, 69.184), (57204, 68.184), (56109, 67.184), (54832, 66.184)
  , (53736, 65.184), (51179, 64.184), (50630, 63.184), (50083, 62.184)
  , (49534, 61.184), (49169, 60.184), (48804, 59.184), (48257, 58.184)
  , (47892, 57.184), (47161, 56.184), (46247, 55.184), (45516, 54.184)
  , (45151, 53.184), (44786, 52.184), (44239, 51.184), (43874, 50.184)
  , (43509, 49.184), (43144, 48.184), (42778, 47.184), (42413, 46.184)
  , (42048, 45.184), (41683, 44.184), (41499, 43.184), (41317, 42.184) ]

-- | TT minus UTC on a day, in seconds (42.184 for days before 1972).
ttMinusUtc :: Day -> Double
ttMinusUtc (Day n) = case dropWhile ((> n) . fst) leaps of
  (_, d) : _ -> d
  [] -> 42.184

fromUtc :: UtcTime -> Instant
fromUtc (UtcTime day@(Day n) s) =
  Instant (fromIntegral (n - 51544) * 86400 + s - 43200 + ttMinusUtc day)

-- | The UTC day and second of an instant. During a leap second the second
-- is from 86400 up to 86401.
toUtc :: Instant -> UtcTime
toUtc (Instant tt) = case [ u | n <- [guess, guess - 1], Just u <- [on n] ] of
  u : _ -> u
  [] -> UtcTime (Day guess) (second guess)
  where
    -- TT is ahead of UTC (by less than two minutes), so the UTC day is the
    -- TT day or the one before
    guess = 51544 + floor ((tt + 43200) / 86400)
    second n = tt - ttMinusUtc (Day n) + 43200 - 86400 * fromIntegral (n - 51544)
    -- the day n, if the instant is in it: a day with a leap second at its
    -- end is 86401 s long
    on n | s >= 0 && s < 86400 + ttMinusUtc (Day (n + 1)) - ttMinusUtc (Day n) = Just (UtcTime (Day n) s)
         | otherwise = Nothing
      where s = second n

--------------------------------------------------------------------------------
-- Other time scales

-- | From TT seconds since J2000 (2000-01-01 12:00 TT), and back.
fromTT :: Double -> Instant
fromTT = Instant

toTT :: Instant -> Double
toTT (Instant t) = t

-- | GPS time, given as a day number and a fraction of the day, as files of
-- GPS measurements give it. GPS time keeps TAI - 19 s, without leap seconds.
fromGpsDay :: Double -> Instant
fromGpsDay t = Instant ((t - 51544.5) * 86400 + 51.184)

--------------------------------------------------------------------------------
-- Counts used elsewhere

-- | The Julian date in UTC: days since noon on 4713-01-01 BC, counted in
-- UTC days. Used by older formulas, such as SGP4 and sidereal time.
julianDateUtc :: Instant -> Double
julianDateUtc i = fromIntegral (n + 2400000) + 0.5 + s / 86400
  where UtcTime (Day n) s = toUtc i

fromJulianDateUtc :: Double -> Instant
fromJulianDateUtc jd = fromUtc (UtcTime (Day n) ((m - fromIntegral n) * 86400))
  where
    m = jd - 2400000.5
    n = floor m

-- | Milliseconds since 1970-01-01 00:00 UTC, as computers count, leaving out
-- leap seconds.
fromUnixMilliseconds :: Double -> Instant
fromUnixMilliseconds ms = fromUtc (UtcTime (Day n) (s - 86400 * fromIntegral n))
  where
    s = ms / 1000 + 40587 * 86400 -- seconds since the start of MJD 0
    n = floor (s / 86400)

toUnixMilliseconds :: Instant -> Double
toUnixMilliseconds i = (fromIntegral (n - 40587) * 86400 + s) * 1000
  where UtcTime (Day n) s = toUtc i
