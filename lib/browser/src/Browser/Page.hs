-- | The page around a program running in the browser: text passed to and
-- from JavaScript, the clock, and a call for every frame the screen shows.
-- For GHC's WebAssembly backend only.
module Browser.Page
  ( jsString, fromJS, now, everyFrame
  ) where

import GHC.Wasm.Prim (JSString (..), JSVal, fromJSString, toJSString)

-- | A Haskell string as a JavaScript one.
jsString :: String -> JSVal
jsString s = case toJSString s of JSString v -> v

-- | A JavaScript string as a Haskell one.
fromJS :: JSVal -> String
fromJS = fromJSString . JSString

-- | Milliseconds since the page was opened (performance.now()).
foreign import javascript unsafe "performance.now()" now :: IO Double

foreign import javascript "wrapper sync"
  newFrameHandler :: (Double -> IO ()) -> IO JSVal

foreign import javascript unsafe
  "const loop = t => { $1(t); requestAnimationFrame(loop); }; requestAnimationFrame(loop);"
  animate :: JSVal -> IO ()

-- | Calls the action before each frame is drawn, with the time of the
-- frame (milliseconds, as 'now').
everyFrame :: (Double -> IO ()) -> IO ()
everyFrame f = animate =<< newFrameHandler f
