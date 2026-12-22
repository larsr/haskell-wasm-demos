-- | Two-line element sets, the format SGP4 elements are published in.
module Orbit.Tle (fromTle) where

import Data.Char (isSpace)
import Orbit.Sgp4 (Elements (..), epochFromYearDays)

-- | The elements in the two lines.
fromTle :: String -> String -> Elements
fromTle l1 l2 = Elements
  { elEpoch = epochFromYearDays year (number (cut 20 32 l1))
  , elBstar = impliedDecimal (cut 53 61 l1)
  , elInclo = degrees (cut 8 16 l2)
  , elNodeo = degrees (cut 17 25 l2)
  , elEcco = number ('.' : map (\c -> if c == ' ' then '0' else c) (cut 26 33 l2))
  , elArgpo = degrees (cut 34 42 l2)
  , elMo = degrees (cut 43 51 l2)
  , elNo = number (cut 52 63 l2) / (1440.0 / (2.0 * pi))
  }
  where
    yy = read (cut 18 20 l1) :: Int
    year = if yy < 57 then yy + 2000 else yy + 1900
    degrees s = number s * (pi / 180)

-- | Characters from position a up to (not including) b, counting from 0.
cut :: Int -> Int -> String -> String
cut a b = take (b - a) . drop a

-- | A number that may start with "." or "+".
number :: String -> Double
number s = case trim s of
  '+' : rest -> number rest
  '-' : rest -> negate (number rest)
  t@('.' : _) -> read ('0' : t)
  t -> read t
  where trim = f . f where f = reverse . dropWhile isSpace

-- | " 12345-4" means 0.12345e-4.
impliedDecimal :: String -> Double
impliedDecimal field = case field of
  '-' : r -> negate (value r)
  '+' : r -> value r
  ' ' : r -> value r
  r -> value r
  where
    value r = let (mantissa, expo) = splitAt (length r - 2) r
              in number ('.' : mantissa) * 10 ** number expo
