-- | A satellite's path, from the forces on it.
module Predictions.Motion (Stepper, rk4, extrapolated, propagate) where

import Numerics.Integrate (State, Stepper, extrapolated, rk4)
import qualified Numerics.Integrate as I
import Predictions.Env (Env)
import Predictions.Force (Force)

-- | The states every h seconds from the start, without end (take what you
-- need), under a force; the surroundings are given for each time.
propagate :: Stepper -> Double -> (Double -> Env) -> Force -> State -> [(Double, State)]
propagate step h env force = I.propagate step h (\t -> force (env t))
