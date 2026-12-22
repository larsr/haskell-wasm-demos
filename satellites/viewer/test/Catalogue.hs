-- | Checks 'Catalogue.computed' on an object whose elements are two years
-- old (TBA 270301 in Space-Track's catalogue of 2026-12-22): its orbit
-- decayed within weeks, and long after that SGP4 gives positions again,
-- 10^12 km away, which the viewer drew as stripes across the map.
module Main (main) where

import Catalogue
import Control.Monad (unless)
import Data.Maybe (isNothing)
import GHC.Arr (listArray)
import Geometry.Frame (In (..))
import Geometry.Vector (norm)
import Space.Sgp4 (OpsMode (..), fromOmm, sgp4init)
import System.Exit (exitFailure)
import Time

main :: IO ()
main = do
  let (el, jd) = fromOmm 2025 14.98808 0.015640519 0.00089928 10.4986 98.9446 349.6448 15.53440402 95.5651
      epoch = fromJulianDateUtc jd
      one x = listArray (0, 0) [x]
      cat = Catalogue 1 (one (sgp4init Improved el)) (one el) (one epoch) (one Unknown) epoch
      at d = positionAt cat (later (days d) epoch) (Satellite 0)
      height d = fmap (\(In p) -> norm p - 6378) (at d)
      everyDay = [ (d, at d) | d <- [0, 1 .. 730] ]
      checks =
        [ ("in orbit a day after its epoch", maybe False (\h -> h > 300 && h < 500) (height 1))
        , ("decayed after 50 days", isNothing (at 50))
        , ("no position two years later", isNothing (at 712))
        , ("every day for two years: none or within 10^6 km", and [ maybe True (\(In p) -> norm p < 1e6) q | (_, q) <- everyDay ])
        ]
      failed = [ name | (name, ok) <- checks, not ok ]
  mapM_ (putStrLn . ("FAILED: " ++)) failed
  unless (null failed) exitFailure
  putStrLn (show (length checks) ++ " catalogue checks passed")
