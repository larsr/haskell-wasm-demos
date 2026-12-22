-- | Our own air-density model: the physics that the large models share, and
-- as few fitted numbers as possible (16, where they have 120 to 1200).
--
-- 1. Far up the air has one temperature, which depends on the Sun's light,
--    on storms, and on how near the warm spot of the afternoon is.
-- 2. Going down from there to 120 km the temperature falls to 380 K, along a
--    curve due to Bates that lets the next step be solved exactly.
-- 3. At 120 km the amount of each gas is taken to be always the same. Above,
--    each gas thins out by its own weight, slower in warmer air.
-- 4. The whole is multiplied by a yearly and a half-yearly swing.
--
-- The numbers are fitted to densities measured on board CHAMP and GRACE
-- (app/FitDensity.hs), never to the years used for testing.
module Predictions.Density.Simple (Input (..), input, density, guess, fitted) where

import Geometry.Ellipsoid (Place (..))
import Time (UtcTime (..), dayOfYear)
import Geometry.Vector
import Predictions.Weather

data Input = Input
  { km :: !Double -- ^ height
  , up, sun :: !(V3 Double) -- ^ unit vectors, Earth-fixed: to the place, to the Sun
  , year :: !Double -- ^ the time of year, as an angle
  , light, lightMean :: !Double -- ^ F10.7 of the day before, and over 81 days
  , storm :: !Double -- ^ ap, fading with age
  }

-- | The last coefficient, how fast a storm fades (hours), is needed already
-- here.
input :: [Double] -> Weather -> UtcTime -> Place -> V3 Double -> Input
input c w m p s = Input
  { km = height p / 1000
  , up = V3 (cos (latitude p) * cos (longitude p)) (cos (latitude p) * sin (longitude p)) (sin (latitude p))
  , sun = s
  , year = 2 * pi * (fromIntegral (dayOfYear (utcDay m)) + utcSecond m / 86400) / 365.25
  , light = fluxYesterday w m, lightMean = fluxMean w m
  , storm = apFading (last c) w m
  }

-- | kg/m³, from the 16 coefficients.
density :: [Double] -> Input -> Double
density c i = case c of
  [t0, perMean, perDay, perAp, quick, bulge, lag, season, oxygen, helium, nitrogen, y1, y2, y3, y4, _] ->
    let -- the warm spot follows the Sun some hours behind
        V3 sx sy sz = sun i
        a = lag * pi / 12
        warm = V3 (sx * cos a - sy * sin a) (sx * sin a + sy * cos a) (season * sz)
        far = (t0 + perMean * lightMean i + perDay * (light i - lightMean i)
                  + perAp * storm i + quick * (1 - exp (-0.08 * storm i)))
              * (1 + bulge * dot (up i) warm)
        -- height above 120 km, shrunk so that gravity can be taken as constant
        z = (km i - 120) * (6356.8 + 120) / (6356.8 + km i)
        t = far - (far - 380) * exp (-steep * z)
        steep = 0.02 -- per km
        -- molar mass (g/mol), drift towards the warm, log of kg/m³ at 120 km
        gas molar drift amount = exp (amount + (1 + drift + w) * log (380 / t) - w * steep * z)
          where w = molar * 9.447 / (8.3145 * steep * far)
        swing = y1 * cos (year i) + y2 * sin (year i) + y3 * cos (2 * year i) + y4 * sin (2 * year i)
    in exp swing * (gas 16 0 oxygen + gas 4 (-0.38) helium + gas 28 0 nitrogen)
  _ -> error "Predictions.Density.Simple: 16 coefficients are needed"

-- | Where the fitting starts: round numbers from textbooks.
guess :: [Double]
guess = [400, 3.3, 1.5, 1, 100, 0.13, 2, 1, log 2.0e-9, log 2.5e-13, log 1.7e-8, 0, 0, 0, 0, 12]

-- | The result of app/FitDensity.hs, from CHAMP and GRACE, 2001 to 2017. They
-- make sense: the warm spot comes 2.5 hours after the Sun, and a storm's heat
-- fades in 10 hours.
fitted :: [Double]
fitted =
  [ 335.718, 4.88973, 1.99037, 0.930, 118.15 -- temperature, K
  , 0.144404, 2.5172, 1.0025 -- the warm spot
  , -20.31054, -28.90888, -20.27754 -- oxygen, helium, nitrogen
  , 0.111899, 0.0754228, -0.138714, -0.0781064 -- the seasons
  , 10.134 ]
