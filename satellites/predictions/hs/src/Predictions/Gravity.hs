{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The Earth's gravity field as spherical harmonics.
--
-- The potential outside the Earth is
--
-- > U = GM/r * sum_{n,m} (R/r)^n P_nm(sin lat) (C_nm cos(m lon) + S_nm sin(m lon))
--
-- where n is the degree and m the order. C_20 (the flattening) is a
-- thousand times larger than any other term; a field of degree 40
-- resolves features about 500 km across. The coefficients change a
-- little with time: a yearly trend, and yearly and half-yearly waves.
module Predictions.Gravity
  ( Field (..), readField
  , Coeffs, coeffsAt, hourly, normalised
  , harmonics, byOrder
  ) where

import Control.Monad (forM_)
import Control.Monad.ST (ST)
import Data.Array.Base (unsafeAt, unsafeRead, unsafeWrite)
import Data.Array.ST (STUArray, newArray, runSTUArray)
import Data.Complex (Complex (..))
import qualified Data.Array as A
import Data.Array.Unboxed (UArray, listArray, (!))
import qualified Data.ByteString.Char8 as B
import qualified Data.Map.Strict as M
import Table.Text (number)
import Geometry.Vector
import Time (Date (Date), Duration, Instant, between, dayOf, fromTT, inSeconds, later, modifiedJulianDay, seconds)

-- | One normalised coefficient pair and how it changes with time.
data Term = Term
  { _cs0 :: !(Double, Double) -- ^ at the reference time
  , _epoch :: !Instant -- ^ reference time
  , trend :: !(Double, Double) -- ^ per year
  , waves :: [(Double, (Double, Double), (Double, Double))]
    -- ^ period in years, cosine and sine amplitudes
  }

data Field = Field
  { gm :: !Double -- ^ m³/s²
  , refRadius :: !Double -- ^ m
  , maxDegree :: !Int
  , terms :: !(M.Map (Int, Int) Term)
  }

year :: Double
year = 365.25 * 86400

-- | Read a field in the ICGEM format, up to the given degree and order (see
-- 'Predictions.Datasets.gravityField').
readField :: Int -> FilePath -> IO Field
readField deg path = do
  ls <- map B.words . B.lines <$> B.readFile path
  let header k = case [ number v | [k', v] <- ls, k' == k ] of
        v : _ -> v
        [] -> error (path ++ ": no " ++ B.unpack k)
      ts = foldl step M.empty [ w | w@(k : _) <- ls, k `elem` ["gfc", "gfct", "trnd", "acos", "asin"] ]
  pure (Field (header "earth_gravity_constant") (header "radius") deg ts)
  where
    step !m (kind : sn : sm : rest)
      | n > deg = m
      | otherwise = case kind of
          "gfc" -> M.insert (n, o) (Term cs (fromTT 0) (0, 0) []) m
          "gfct" -> M.insert (n, o) (Term cs (dateJ2000 (last rest)) (0, 0) []) m
          "trnd" -> adjust (\t -> t { trend = cs })
          "acos" -> adjust (\t -> t { waves = (period, cs, (0, 0)) : waves t })
          "asin" -> adjust (\t -> t { waves = (period, (0, 0), cs) : waves t })
          _ -> m
      where
        n = round (number sn); o = round (number sm) :: Int
        cs = case map number (take 2 rest) of { [c, s] -> (c, s); _ -> (0, 0) }
        period = number (last rest)
        adjust f = M.adjust f (n, o) m
    step m _ = m

-- | Noon (TT) on a day "yyyymmdd". The format does not say what time of day
-- is meant; noon is what Orekit assumes. (Midnight would move a satellite by
-- about a metre in 7 days.)
dateJ2000 :: B.ByteString -> Instant
dateJ2000 s = fromTT (fromIntegral (modifiedJulianDay (dayOf (Date y mo d)) - 51544) * 86400)
  where
    ymd = round (number s) :: Int
    (y, md) = ymd `divMod` 10000
    (mo, d) = md `divMod` 100

-- | Normalised C_nm and S_nm at a time.
normalised :: Field -> Instant -> (Int, Int) -> (Double, Double)
normalised f t nm = case M.lookup nm (terms f) of
  Nothing -> (0, 0)
  Just (Term cs t0 tr ws) -> cs .+ (y .* tr) .+ foldr (.+) (0, 0)
      [ (cos w .* c) .+ (sin w .* s) | (p, c, s) <- ws, let w = 2 * pi * y / p ]
    where y = inSeconds (between t0 t) / year
  where
    (a, b) .+ (c, d) = (a + c, b + d)
    k .* (a, b) = (k * a, k * b)

-- | Unnormalised coefficients at one time, ready for 'harmonics'.
data Coeffs = Coeffs !Int !Double !Double !(UArray Int Double) !(UArray Int Double)

coeffsAt :: Field -> Instant -> Coeffs
coeffsAt f t = Coeffs deg (gm f) (refRadius f) (build fst) (build snd)
  where
    deg = maxDegree f
    build part = listArray (0, (deg + 1) * (deg + 1) - 1)
      [ if m > n then 0 else scale n m * part (normalised f t (n, m)) | n <- [0 .. deg], m <- [0 .. deg] ]
    -- sqrt((2 - δ_0m) (2n + 1) (n - m)! / (n + m)!)
    scale n m = sqrt ((if m == 0 then 1 else 2) * fromIntegral (2 * n + 1)
                      / product [ fromIntegral k | k <- [n - m + 1 .. n + m] ])

-- | The coefficients as a function of seconds t from an epoch, for t from a
-- to b, worked out once per hour: they change by less than one part in 10^13
-- in an hour.
hourly :: Field -> Instant -> Duration -> Duration -> (Double -> Coeffs)
hourly f epoch a b = \t -> table ! max lo (min hi (round (t / 3600)))
  where
    lo = floor (inSeconds a / 3600) :: Int
    hi = ceiling (inSeconds b / 3600)
    table = A.listArray (lo, hi) [ coeffsAt f (later (seconds (3600 * fromIntegral k)) epoch) | k <- [lo .. hi] ] :: A.Array Int Coeffs

-- | For "Predictions.GeometricForce": GM, the reference radius, and for each
-- order m the unnormalised C - iS for n = m, m+1, ... (0 for n = 0).
byOrder :: Coeffs -> (Double, Double, [[Complex Double]])
byOrder (Coeffs deg mu r0 c s) = (mu, r0,
  [ [ if n == 0 then 0 else (c ! i) :+ negate (s ! i) | n <- [m .. deg], let i = n * (deg + 1) + m ] | m <- [0 .. deg] ])

-- | The acceleration from every term of degree 1 and up (all but GM/r²),
-- at a position in the Earth-fixed frame.
--
-- Cunningham's recursion (Montenbruck & Gill, Satellite Orbits, 3.2.4):
-- V_nm and W_nm are (R/r)^(n+1) P_nm(sin lat) times cos and sin of m lon.
-- Each one follows from the two before it, and the acceleration is a sum
-- of their products with the coefficients, with no singularity at the poles.
harmonics :: Coeffs -> V3 Double -> V3 Double
harmonics (Coeffs deg mu r0 c s) (V3 x y z) = (mu / (r0 * r0)) *^ sumUp 1 0 zero
  where
    r2 = x * x + y * y + z * z
    rho = r0 * r0 / r2
    x0 = r0 * x / r2; y0 = r0 * y / r2; z0 = r0 * z / r2
    size = deg + 2 -- V and W are needed one degree higher
    idx n m = n * size + m
    vw = runSTUArray (fill size (r0 / sqrt r2) rho x0 y0 z0)
    v n m = unsafeAt vw (2 * idx n m)
    w n m = unsafeAt vw (2 * idx n m + 1)
    cf n m = c ! (n * (deg + 1) + m)
    sf n m = s ! (n * (deg + 1) + m)

    sumUp !n !m !acc
      | n > deg = acc
      | m > n = sumUp (n + 1) 0 acc
      | otherwise = sumUp n (m + 1) (acc ^+^ term n m)

    term n m
      | m == 0 = V3 (-cnm * v (n + 1) 1) (-cnm * w (n + 1) 1) zpart
      | otherwise = V3
          (0.5 * (-cnm * v (n + 1) (m + 1) - snm * w (n + 1) (m + 1)
                  + k * (cnm * v (n + 1) (m - 1) + snm * w (n + 1) (m - 1))))
          (0.5 * (-cnm * w (n + 1) (m + 1) + snm * v (n + 1) (m + 1)
                  + k * (-cnm * w (n + 1) (m - 1) + snm * v (n + 1) (m - 1))))
          zpart
      where
        cnm = cf n m; snm = sf n m
        k = fromIntegral ((n - m + 2) * (n - m + 1))
        zpart = fromIntegral (n - m + 1) * (-cnm * v (n + 1) m - snm * w (n + 1) m)

-- | Fill V (even places) and W (odd places) for n, m < size.
fill :: Int -> Double -> Double -> Double -> Double -> Double -> ST s (STUArray s Int Double)
fill size v00 rho x0 y0 z0 = do
  a <- newArray (0, 2 * size * size - 1) 0
  let at n m = 2 * (n * size + m)
      get n m = do { p <- unsafeRead a (at n m); q <- unsafeRead a (at n m + 1); pure (p, q) }
      put n m (p, q) = unsafeWrite a (at n m) p >> unsafeWrite a (at n m + 1) q
  put 0 0 (v00, 0)
  forM_ [0 .. size - 1] $ \m -> do
    -- along the diagonal, n = m
    if m == 0 then pure () else do
      (p, q) <- get (m - 1) (m - 1)
      let k = fromIntegral (2 * m - 1)
      put m m (k * (x0 * p - y0 * q), k * (x0 * q + y0 * p))
    -- then down each column, n = m+1, m+2, ...
    forM_ [m + 1 .. size - 1] $ \n -> do
      (p1, q1) <- get (n - 1) m
      (p2, q2) <- if n >= m + 2 then get (n - 2) m else pure (0, 0)
      let a1 = fromIntegral (2 * n - 1) / fromIntegral (n - m) * z0
          a2 = fromIntegral (n + m - 1) / fromIntegral (n - m) * rho
      put n m (a1 * p1 - a2 * p2, a1 * q1 - a2 * q2)
  pure a
