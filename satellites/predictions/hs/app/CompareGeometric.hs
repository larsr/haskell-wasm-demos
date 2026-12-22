-- | The geometric-algebra version against the vector version and Orekit.
--
-- Usage: compare-geometric DIR GRAVITY-FILE
module Main (main) where

import Control.Exception (evaluate)
import Control.Monad (forM_, when)
import Predictions.Case
import qualified Predictions.Force as F
import Predictions.Geometric
import Predictions.GeometricForce
import Predictions.Gravity (coeffsAt, hourly, byOrder)
import qualified Predictions.Motion as I
import Table.Text (table)
import Geometry.Frame (In (..))
import Geometry.Vector (V3 (..), norm, (^-^))
import Time (later, seconds)
import System.CPUTime (getCPUTime)
import System.Environment (getArgs)
import Text.Printf (printf)

main :: IO ()
main = do
  args <- getArgs
  (dir, c) <- case args of
    [d, g] -> (,) d <$> loadCase d g
    _ -> error "usage: compare-geometric DIR GRAVITY-FILE"
  rows <- table (dir ++ "/states.txt")
  let num = constant c
      gm = num "mu"
      gravity cs w r _ = let (g, r0, amounts) = cs (time w)
                         in turn (rev (toEarth w)) (harmonics g r0 amounts (turn (toEarth w) r))
      perMass a k = num a * num k / num "mass"
      others cs =
        [ ("harmonics", gravity cs)
        , ("sun", tide (num "gm_sun") sun), ("moon", tide (num "gm_moon") moon)
        , ("srp", sunlight (num "srp_p_ref" * num "srp_d_ref" ^ (2 :: Int) * perMass "srp_area" "cr")
                    (lighting (num "earth_a") (num "earth_f") (num "sun_radius")))
        , ("drag", drag (\w _ -> measured c (env c (time w)) (In (V3 0 0 0))) (perMass "area" "cd")) ]
      exact = byOrder . coeffsAt (field c) . (\t -> later (seconds t) (epoch c))
      cached = const (byOrder (hourly (field c) (epoch c) (seconds (-90000)) (seconds 700000) 0))
      world = fromEnv . env c

  printf "%s\n\n1. Forces against Orekit, largest relative difference\n" (title c)
  forM_ (zip [0 :: Int ..] (("central", central gm) : others exact)) $ \(k, (name, f)) -> do
    let pairs = [ (toV3 (f (world t) (fromV3 (F.pos s)) (fromV3 (F.vel s))), V3 x y z)
                | row@(t : _) <- rows, Just s <- [rowState row], x : y : z : _ <- [drop (7 + 3 * k) row] ]
        big = maximum [ norm o | (_, o) <- pairs ]
    when (big > 0) $ printf "   %-10s %8.1e\n" (name :: String) (maximum [ norm (a ^-^ o) | (a, o) <- pairs ] / big)

  let perturbing w r v = sum [ f w r v | (_, f) <- others cached ]
      whole w r v = central gm w r v + perturbing w r v
      vec = vectorMotion world whole
      spi = spinorMotion gm world perturbing
      begin = (fromV3 (F.pos (orekitStart c)), fromV3 (F.vel (orekitStart c)))
      a0 = norm (F.pos (orekitStart c))
      day = 86400
      plainPath h days = F.pos (snd (I.propagate (I.extrapolated 4) h (env c)
        (F.total (map snd (allForces (forces c) (orekitCd c)))) (orekitStart c) !! round (days * day / h)))
      to m h days from = toV3 (fst (upTo 4 m h (days * day) from))
  printf "\n2. One day, in steps of 60 s: position, and the time it took\n"
  (p1, t1) <- timed (plainPath 60 1)
  (p2, t2) <- timed (to vec 60 1 begin)
  (p3, t3) <- timed (to spi (60 / a0) 1 begin)
  printf "   vectors (Predictions.Force)             %6.2f s\n" t1
  printf "   geometric algebra, r and v        %6.2f s, differs %.1e m\n" t2 (norm (p2 ^-^ p1))
  printf "   geometric algebra, spinor         %6.2f s, differs %.1e m\n" t3 (norm (p3 ^-^ p1))

  printf "\n3. Error after one day (m) with ever longer steps, for the same amount of work\n"
  let sweep :: String -> (MV, MV) -> Double -> IO ()
      sweep label from axis = do
        let fine = to vec 10 1 from
        printf "   %s\n   %20s %14s %14s\n" label "steps per turn" "r and v" "spinor"
        forM_ [10, 20, 40, 80 :: Double] $ \n -> do
          let period = 2 * pi * sqrt (axis ^ (3 :: Int) / gm)
          printf "   %20.0f %14.2e %14.2e\n" n (norm (to vec (period / n) 1 from ^-^ fine))
            (norm (to spi (period / n / axis) 1 from ^-^ fine))
  sweep "this orbit (nearly a circle)" begin a0
  -- the same place, 35 % faster: an ellipse of eccentricity about 0.8
  let k = 1.35
      speed2 = k * k * size2 (snd begin)
      axis = 1 / (2 / a0 - speed2 / gm)
  sweep "an elongated orbit, from 500 km up" (fst begin, scalar k * snd begin) axis
  where
    timed x = do
      t0 <- getCPUTime
      y <- evaluate x
      t1 <- getCPUTime
      pure (y, fromIntegral (t1 - t0) * 1e-12 :: Double)
