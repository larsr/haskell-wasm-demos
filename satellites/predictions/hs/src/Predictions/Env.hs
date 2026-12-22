-- | Where everything is at one moment: how the Earth is turned, and where
-- the Sun and the Moon are.
--
-- The table version below reads what Orekit computed (IERS 2010 Earth
-- orientation, DE440 ephemerides). Our own computations can replace it
-- without touching the forces: they only see an 'Env'.
module Predictions.Env (Env (..), tableEnv) where

import Numerics.Samples
import Geometry.Vector

data Env = Env
  { time :: !Double -- ^ seconds since the start of the prediction
  , toEarth :: !Rot -- ^ from GCRF (inertial) to ITRF (Earth-fixed)
  , spin :: !V3 -- ^ the Earth's angular velocity in GCRF, rad/s
  , sun, moon :: !V3 -- ^ positions in GCRF, m
  }

-- | From rows of: t, the matrix GCRF -> ITRF, spin, Sun, Moon.
tableEnv :: [[Double]] -> Double -> Env
tableEnv rows = \t -> Env t (turning s 0 t) (cubicV3 s 9 t) (cubicV3 s 12 t) (cubicV3 s 15 t)
  where s = samples [ (t, v) | t : v <- rows ]
