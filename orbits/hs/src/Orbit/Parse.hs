{-# LANGUAGE OverloadedStrings #-}

-- | Reading plain text tables of numbers. ByteString, not String: the
-- gravity file is not UTF-8, and the density tables are long.
module Orbit.Parse (number, table, B.words, B.lines) where

import qualified Data.ByteString.Char8 as B
import Data.Char (digitToInt, isDigit)

-- | A decimal number: "-1.25e-3", "20050101", "nan". Right to within one
-- unit in the last place.
number :: B.ByteString -> Double
number s0
  | s == "nan" || s == "NaN" = 0 / 0
  | otherwise = sign * fromIntegral mantissa * 10 ^^ (expo - B.length frac)
  where
    (sign, s) = case B.uncons s0 of
      Just ('-', r) -> (-1, r)
      Just ('+', r) -> (1, r)
      _ -> (1, s0)
    (whole, rest) = B.span isDigit s
    (frac, rest') = case B.uncons rest of
      Just ('.', r) -> B.span isDigit r
      _ -> (B.empty, rest)
    mantissa = B.foldl' (\a c -> a * 10 + toInteger (digitToInt c)) 0 (B.append whole frac)
    expo = case B.uncons rest' of
      Just (c, r) | c `B.elem` "eEdD" -> integer r
      _ -> 0
    integer r = case B.uncons r of
      Just ('-', d) -> negate (digits d)
      Just ('+', d) -> digits d
      _ -> digits r
    digits = B.foldl' (\a c -> a * 10 + digitToInt c) 0

-- | A file with one record of numbers per line.
table :: FilePath -> IO [[Double]]
table path = map (map number . B.words) . filter (not . B.null) . B.lines <$> B.readFile path
