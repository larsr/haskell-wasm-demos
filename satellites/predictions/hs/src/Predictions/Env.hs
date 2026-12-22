-- | Where everything is at one moment: how the Earth is turned, and where
-- the Sun and the Moon are.
--
-- The table version below reads what Orekit computed (IERS 2010 Earth
-- orientation, DE440 ephemerides). Our own computations can replace it
-- without touching the forces: they only see an 'Env'.
module Predictions.Env (Env (..), tableEnv) where

import Geometry.Frame (In (..), Turn, fromRotation)
import Numerics.Samples
import Space.Frame (EarthFixed, Gcrf)

data Env = Env
  { time :: !Double -- ^ seconds since the start of the prediction
  , toEarth :: !(Turn Gcrf EarthFixed) -- ^ how the Earth is turned
  , spin :: !(In Gcrf) -- ^ the Earth's angular velocity, rad/s
  , sun, moon :: !(In Gcrf) -- ^ positions, m
  }

-- | From rows of: t, the matrix GCRF -> ITRF, spin, Sun, Moon.
tableEnv :: [[Double]] -> Double -> Env
tableEnv rows = \t -> Env t (fromRotation (turning s 0 t)) (In (cubicV3 s 9 t)) (In (cubicV3 s 12 t)) (In (cubicV3 s 15 t))
  where s = samples [ (t, v) | t : v <- rows ]
