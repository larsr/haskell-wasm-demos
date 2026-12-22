-- | Checks of the time library against known dates and against itself.
module Main (main) where

import Control.Monad (unless)
import System.Exit (exitFailure)
import Time

checks :: [(String, Bool)]
checks =
  [ ("MJD 0 is 1858-11-17", dateOf (fromModifiedJulianDay 0) == Date 1858 11 17)
  , ("2000-01-01 is MJD 51544", modifiedJulianDay (dayOf (Date 2000 1 1)) == 51544)
  , ("dates and days agree, 1600-2400", and [ dateOf (dayOf d) == d | d <- dates [1600 .. 2400] ])
  , ("days follow one another", and (zipWith (\a b -> b == nextDay a) ds (drop 1 ds)))
  , ("leap years", filter isLeapYear [1896, 1900, 1904, 2000, 2024, 2025, 2100, 2400] == [1896, 1904, 2000, 2024, 2400])
  , ("day of year", map dayOfYear [dayOf (Date 2024 1 1), dayOf (Date 2024 12 31), dayOf (Date 2025 12 31)] == [1, 366, 365])
  , ("J2000 is 2000-01-01 11:58:55.816 UTC", toUtc (fromTT 0) == UtcTime (dayOf (Date 2000 1 1)) 43135.816)
  , ("TT - UTC is 69.184 s since 2017", ttMinusUtc (dayOf (Date 2026 12 22)) == 69.184 && ttMinusUtc (dayOf (Date 2016 12 31)) == 68.184)
  , ("UTC there and back", and [ close (utcSecond (toUtc (fromUtc u))) (utcSecond u) && utcDay (toUtc (fromUtc u)) == utcDay u
                              | d <- [41317, 45000 .. 61000], s <- [0, 1234.5, 86399], let u = UtcTime (fromModifiedJulianDay d) s ])
  , ("UTC there and back around leap seconds", and [ utcDay v == utcDay u && close (utcSecond v) (utcSecond u)
                              | d <- [57754, 57204, 56109, 41499],  n <- [d - 1, d], s <- [0, 0.5, 60, 86330, 86340, 86399, 86399.5]
                                ++ [ 86400.5 | n == d - 1 ], let u = UtcTime (fromModifiedJulianDay n) s, let v = toUtc (fromUtc u) ])
  , ("a leap second is the 61st second of its minute", utcSecond (toUtc (later (seconds 0.25) (fromUtc (UtcTime (dayOf (Date 2016 12 31)) 86400)))) `close` 86400.25)
  , ("Unix time 0 is 1970-01-01", toUtc (fromUnixMilliseconds 0) == UtcTime (dayOf (Date 1970 1 1)) 0)
  , ("Julian date of J2000 noon UTC", julianDateUtc (fromUtc (UtcTime (dayOf (Date 2000 1 1)) 43200)) == 2451545.0)
  , ("GPS is 18 s ahead of UTC in 2024", close (inSeconds (between (fromUtc (UtcTime (dayOf (Date 2024 5 10)) 0)) (fromGpsDay 60440))) (-18))
  , ("durations", inMinutes (hours 2) == 120 && inDays (hours 36) == 1.5 && inSeconds (between (fromTT 10) (later (minutes 1) (fromTT 10))) == 60)
  ]
  where
    dates ys = [ Date y m d | y <- ys, m <- [1 .. 12], d <- [1 .. monthLength y m] ]
    ds = map dayOf (dates [1999 .. 2001])
    monthLength y m = [31, if isLeapYear y then 29 else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31] !! (m - 1)
    close a b = abs (a - b) < 1e-6

main :: IO ()
main = do
  let failed = [ name | (name, ok) <- checks, not ok ]
  mapM_ (putStrLn . ("FAILED: " ++)) failed
  unless (null failed) exitFailure
  putStrLn (show (length checks) ++ " checks passed")
