-- | Checks 'Drawn.movedOn' against SGP4: a sample of the catalogue (every
-- 125th object of Space-Track's on 2026-12-22, in elements.txt: year and
-- day of the epoch, BSTAR, eccentricity, argument of perigee, inclination,
-- mean anomaly, mean motion, node), each computed 1000 minutes after its
-- epoch and moved on from there.
module Main (main) where

import Control.Monad (unless)
import Data.List (sort)
import Drawn (movedOn)
import Geometry.Vector
import Space.Sgp4
import System.Exit (exitFailure)

at :: Satrec -> Double -> Maybe (V3 Double, V3 Double)
at s t = sgp4 s t (const Nothing) (\x y z vx vy vz -> Just (V3 x y z, 60 *^ V3 vx vy vz))

main :: IO ()
main = do
  rows <- map (map read . words) . lines <$> readFile "test/elements.txt" -- cabal runs tests in the package's folder
  let sats = [ sgp4init Improved (fst (fromOmm (round y) d b e ap i ma mm nd)) | [y, d, b, e, ap, i, ma, mm, nd] <- rows ]
      t0 = 1000
      -- the distance 99% of the satellites are within, after dt minutes
      off dt = let es = sort [ norm (movedOn p v dt ^-^ q) | s <- sats, Just (p, v) <- [at s t0], Just (q, _) <- [at s (t0 + dt)] ]
               in es !! floor (0.99 * fromIntegral (length es) :: Double)
      -- limits: about twice what it does now
      checks = [ (dt, limit, off dt) | (dt, limit) <- [(-5, 2), (0, 1e-9), (1, 0.3), (5, 2), (30, 60)] ]
      failed = [ c | c@(_, limit, km) <- checks, not (km <= limit) ]
  mapM_ (\(dt, limit, km) -> putStrLn ("after " ++ show dt ++ " min: 99% within " ++ show km ++ " km (limit " ++ show limit ++ ")")) checks
  unless (length sats > 200) (putStrLn "too few satellites read" >> exitFailure)
  unless (null failed) (putStrLn "FAILED: moved on too far from SGP4" >> exitFailure)
  putStrLn "movedOn checks passed"
