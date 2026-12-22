{-# LANGUAGE Strict #-}

-- | Stepping a motion forward in time: a position and a velocity, driven by
-- an acceleration that depends on the time and on both.
module Numerics.Integrate (State (..), Stepper, rk4, extrapolated, propagate) where

import Geometry.Vector

-- | Position and velocity.
data State = State { pos, vel :: V3 Double }
  deriving Show

-- | Advance a state by h from time t, given the acceleration.
type Stepper = (Double -> State -> V3 Double) -> Double -> Double -> State -> State

-- | The classical fourth-order Runge-Kutta method: the error per step
-- falls as h⁵, so halving h makes a 7-day prediction 16 times better.
rk4 :: Stepper
rk4 acc h t (State r v) = State
  (r ^+^ (h / 6) *^ (k1 ^+^ 2 *^ (k2 ^+^ k3) ^+^ k4))
  (v ^+^ (h / 6) *^ (a1 ^+^ 2 *^ (a2 ^+^ a3) ^+^ a4))
  where
    k1 = v;                    a1 = acc t (State r v)
    k2 = v ^+^ (h / 2) *^ a1;  a2 = acc (t + h / 2) (State (r ^+^ (h / 2) *^ k1) k2)
    k3 = v ^+^ (h / 2) *^ a2;  a3 = acc (t + h / 2) (State (r ^+^ (h / 2) *^ k2) k3)
    k4 = v ^+^ h *^ a3;        a4 = acc (t + h) (State (r ^+^ h *^ k3) k4)

-- | Extrapolation (Gragg, Bulirsch, Stoer): cross the step with the simple
-- midpoint rule in 2, 4, 6, ... pieces, and extrapolate the results to
-- infinitely many pieces. The error of the midpoint rule is a series in
-- (h/pieces)², so each extra row gains two orders: @extrapolated 4@ is an
-- eighth-order method, with 24 evaluations per step. It needs no tables of
-- coefficients, and one step may be as long as a minute.
extrapolated :: Int -> Stepper
extrapolated rows acc h t s0 = lastOf (foldl nextRow [] [1 .. rows])
  where
    -- A row holds the successively better values for one number of pieces.
    nextRow prev j = improve (midpoint (2 * j)) (zip [1 ..] prev)
      where
        improve best [] = [best]
        improve best ((k, older) : rest) =
          let q = fromIntegral j / fromIntegral (j - k) :: Double
              better = best `plus` scale (1 / (q * q - 1)) (best `minus` older)
          in best : improve better rest

    midpoint n = go n s0 (s0 `plus` scale d (slope t s0))
      where
        d = h / fromIntegral n
        go :: Int -> State -> State -> State
        go 1 a b = scale 0.5 (a `plus` b `plus` scale d (slope (t + h) b))
        go m a b = go (m - 1) b (a `plus` scale (2 * d) (slope (t + fromIntegral (n - m + 1) * d) b))

    slope u s = State (vel s) (acc u s)
    plus (State a b) (State c e) = State (a ^+^ c) (b ^+^ e)
    minus a b = a `plus` scale (-1) b
    scale k (State a b) = State (k *^ a) (k *^ b)
    lastOf = foldr1 (\_ y -> y)

-- | The states at 0, h, 2h, ..., without end (take what you need).
propagate :: Stepper -> Double -> (Double -> State -> V3 Double) -> State -> [(Double, State)]
propagate step h acc = go 0
  where
    go :: Int -> State -> [(Double, State)]
    go k st = (t, st) : go (k + 1) (step acc h t st)
      where t = h * fromIntegral k
