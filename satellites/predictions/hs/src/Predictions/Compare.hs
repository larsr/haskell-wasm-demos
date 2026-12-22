-- | How far one path is from another.
module Predictions.Compare (rtn) where

import Predictions.Force (State (..))
import Geometry.Vector

-- | The difference to a reference state as (radial, along-track,
-- cross-track): above/below, ahead/behind, to the side.
rtn :: State -> State -> V3 Double
rtn (State r v) (State p _) = V3 (dot d up) (dot d ahead) (dot d side)
  where
    d = p ^-^ r
    up = unit r
    side = unit (cross r v)
    ahead = cross side up
