-- | How much does each force matter? Predict 7 days from the same start
-- with one force left out or simplified at a time, and see how far the
-- satellite ends up from where the full model puts it.
--
-- Usage: contributions DIR GRAVITY-FILE
module Main (main) where

import Control.Monad (forM_)
import Predictions.Case
import Predictions.Force
import Predictions.Gravity
import Predictions.Motion
import Geometry.Vector
import Time (seconds)
import System.Environment (getArgs)
import Text.Printf (printf)

main :: IO ()
main = do
  args <- getArgs
  c <- case args of
    [dir, gfc] -> loadCase dir gfc
    _ -> error "usage: contributions DIR GRAVITY-FILE"
  let full = forces c
      none _ _ = zero
      upTo n = full { field40 = gravity (hourly (field c) { maxDegree = n } (epoch c) (seconds (-90000)) (seconds 700000)) }
      path fs = map (pos . snd) (propagate (extrapolated 4) 60 (env c) (total (map snd (allForces fs (orekitCd c)))) (orekitStart c))
      reference = path full
      variants =
        [ ("a point mass only (no harmonics)", full { field40 = none })
        , ("gravity to degree 2 (flattening)", upTo 2)
        , ("gravity to degree 10", upTo 10)
        , ("gravity to degree 20", upTo 20)
        , ("gravity to degree 30", upTo 30)
        , ("no Sun's gravity", full { sunPull = none })
        , ("no Moon's gravity", full { moonPull = none })
        , ("no sunlight", full { light = none }) ]
        ++ [ ("no air drag", full { air = const none }) | hasAir full ]
  printf "%s: distance from the full model (km)\n%-36s %10s %10s %10s\n" (title c) "" "1 day" "3 days" "7 days"
  forM_ variants $ \(name, fs) -> do
    let other = path fs
        off day = norm (reference !! k ^-^ other !! k) / 1000 where k = 1440 * day
    printf "%-36s %10.3f %10.3f %10.3f\n" (name :: String) (off 1) (off 3) (off 7)
