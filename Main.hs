-- | A rotating square, drawn on an HTML canvas. The same program as the Rust
-- version, but here Haskell also creates the canvas itself.
module Main (main) where

import Data.Foldable (for_)
import GHC.Wasm.Prim (JSVal)

--------------------------------------------------------------------------------
-- Geometry: ordinary Haskell that knows nothing about the browser

-- | Coordinates in pixels, with y pointing down.
data Point = Point !Double !Double

-- | How fast the square turns, in radians per second.
speed :: Double
speed = 1

-- | The corners of a square with side 2, centred on the origin, in drawing order.
unitSquare :: [Point]
unitSquare = [Point (-1) (-1), Point 1 (-1), Point 1 1, Point (-1) 1]

-- | Rotates a point around the origin by an angle in radians.
rotate :: Double -> Point -> Point
rotate angle (Point x y) =
  Point (cos angle * x - sin angle * y) (sin angle * x + cos angle * y)

-- | Multiplies the distance from the origin by a factor.
scale :: Double -> Point -> Point
scale factor (Point x y) = Point (factor * x) (factor * y)

-- | Moves a point by an offset.
translate :: Point -> Point -> Point
translate (Point dx dy) (Point x y) = Point (x + dx) (y + dy)

-- | The corners of the square after some seconds, on a canvas of the given
-- width and height.
square :: Double -> Double -> Double -> [Point]
square seconds width height =
  map (translate centre . scale halfSide . rotate (speed * seconds)) unitSquare
  where
    centre = Point (width / 2) (height / 2)
    halfSide = min width height / 4

--------------------------------------------------------------------------------
-- The browser: each import is a piece of JavaScript with a Haskell type.
-- $1, $2, ... are the arguments. A JSVal is a reference to a JavaScript object;
-- the newtypes keep the different kinds of object apart.

newtype Canvas = Canvas JSVal
newtype Context = Context JSVal

foreign import javascript unsafe "document.body.appendChild(document.createElement('canvas'))"
  newCanvas :: IO Canvas

foreign import javascript unsafe "$1.getContext('2d')"
  getContext :: Canvas -> IO Context

foreign import javascript unsafe "$1.width"
  getWidth :: Canvas -> IO Double

foreign import javascript unsafe "$1.height"
  getHeight :: Canvas -> IO Double

foreign import javascript unsafe "$1.clearRect(0, 0, $2, $3)"
  clear :: Context -> Double -> Double -> IO ()

foreign import javascript unsafe "$1.beginPath()"
  beginPath :: Context -> IO ()

foreign import javascript unsafe "$1.lineTo($2, $3)"
  lineTo :: Context -> Double -> Double -> IO ()

foreign import javascript unsafe "$1.fill()"
  fill :: Context -> IO ()

-- | Gives the canvas one pixel per screen pixel, now and after the window is
-- resized. Resizing resets the drawing settings, so the colour is set here too.
foreign import javascript unsafe
  "const resize = () => { \
  \  $1.width = $1.clientWidth * devicePixelRatio; \
  \  $1.height = $1.clientHeight * devicePixelRatio; \
  \  $2.fillStyle = 'white'; \
  \}; \
  \addEventListener('resize', resize); \
  \resize();"
  followWindowSize :: Canvas -> Context -> IO ()

-- | Turns a Haskell function into a JavaScript function that the browser can
-- call. Its argument is the time in milliseconds.
foreign import javascript "wrapper sync"
  newFrameHandler :: (Double -> IO ()) -> IO JSVal

-- | Calls the handler before each repaint of the screen.
foreign import javascript unsafe
  "const loop = milliseconds => { $1(milliseconds); requestAnimationFrame(loop); }; \
  \requestAnimationFrame(loop);"
  animate :: JSVal -> IO ()

--------------------------------------------------------------------------------
-- The program

-- | Draws one picture. It depends only on the time and the size of the canvas.
draw :: Canvas -> Context -> Double -> IO ()
draw canvas context seconds = do
  width <- getWidth canvas
  height <- getHeight canvas
  clear context width height
  beginPath context
  for_ (square seconds width height) $ \(Point x y) -> lineTo context x y
  fill context

-- | Exported under the name "main", so that index.html can call it.
foreign export javascript "main sync"
  main :: IO ()

main :: IO ()
main = do
  canvas <- newCanvas
  context <- getContext canvas
  followWindowSize canvas context
  animate =<< newFrameHandler (draw canvas context . (/ 1000))
