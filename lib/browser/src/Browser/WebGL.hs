-- | WebGL2, called directly: a canvas filling the page, shader programs,
-- buffers of vertices, textures, and drawing. Data goes to the graphics
-- card straight from the program's memory. For GHC's WebAssembly backend
-- only.
module Browser.WebGL
  ( GL, Program, Buffer, VertexArray, Uniform, Texture
  , newGL, makeProgram, uniformLocation, useProgram
  , uniformMatrix, uniform1, uniform3, uniform4
  , newBuffer, newVertexArray, bindVertexArray, bufferData, attribute
  , loadTexture, bindTexture
  , clearScreen, drawArrays
  , Mode, points, lines, lineStrip, triangles
  ) where

import Foreign.Ptr (Ptr)
import GHC.Wasm.Prim (JSVal)
import Prelude hiding (lines)

newtype GL = GL JSVal
newtype Program = Program JSVal
newtype Buffer = Buffer JSVal
newtype VertexArray = VertexArray JSVal
newtype Uniform = Uniform JSVal
newtype Texture = Texture JSVal

-- | A WebGL2 context on a canvas filling the page, kept at one pixel per
-- screen pixel.
foreign import javascript unsafe
  "const c = document.body.appendChild(document.createElement('canvas')); \
  \const gl = c.getContext('webgl2', { antialias: true }); \
  \const resize = () => { c.width = c.clientWidth * devicePixelRatio; c.height = c.clientHeight * devicePixelRatio; }; \
  \addEventListener('resize', resize); resize(); \
  \return gl;"
  newGL :: IO GL

-- | Compiles and links a vertex and a fragment shader, given as text.
foreign import javascript unsafe
  "const make = (type, source) => { \
  \  const s = $1.createShader(type); $1.shaderSource(s, source); $1.compileShader(s); \
  \  if (!$1.getShaderParameter(s, $1.COMPILE_STATUS)) throw new Error($1.getShaderInfoLog(s)); \
  \  return s; \
  \}; \
  \const p = $1.createProgram(); \
  \$1.attachShader(p, make($1.VERTEX_SHADER, $2)); \
  \$1.attachShader(p, make($1.FRAGMENT_SHADER, $3)); \
  \$1.linkProgram(p); \
  \if (!$1.getProgramParameter(p, $1.LINK_STATUS)) throw new Error($1.getProgramInfoLog(p)); \
  \return p;"
  makeProgram :: GL -> JSVal -> JSVal -> IO Program

foreign import javascript unsafe "$1.getUniformLocation($2, $3)"
  uniformLocation :: GL -> Program -> JSVal -> IO Uniform

foreign import javascript unsafe "$1.useProgram($2)" useProgram :: GL -> Program -> IO ()

-- | A 4 by 4 matrix, from 16 floats in memory.
foreign import javascript unsafe
  "$1.uniformMatrix4fv($2, false, new Float32Array(__exports.memory.buffer, $3, 16))"
  uniformMatrix :: GL -> Uniform -> Ptr Float -> IO ()

foreign import javascript unsafe "$1.uniform1f($2, $3)" uniform1 :: GL -> Uniform -> Double -> IO ()
foreign import javascript unsafe "$1.uniform3f($2, $3, $4, $5)" uniform3 :: GL -> Uniform -> Double -> Double -> Double -> IO ()
foreign import javascript unsafe "$1.uniform4f($2, $3, $4, $5, $6)" uniform4 :: GL -> Uniform -> Double -> Double -> Double -> Double -> IO ()

foreign import javascript unsafe "$1.createBuffer()" newBuffer :: GL -> IO Buffer
foreign import javascript unsafe "$1.createVertexArray()" newVertexArray :: GL -> IO VertexArray
foreign import javascript unsafe "$1.bindVertexArray($2)" bindVertexArray :: GL -> VertexArray -> IO ()

-- | Copies bytes from the program's memory into a buffer, replacing it.
foreign import javascript unsafe
  "$1.bindBuffer($1.ARRAY_BUFFER, $2); \
  \$1.bufferData($1.ARRAY_BUFFER, new Uint8Array(__exports.memory.buffer, $3, $4), $1.DYNAMIC_DRAW);"
  bufferData :: GL -> Buffer -> Ptr a -> Int -> IO ()

-- | Feeds a vertex attribute from floats in a buffer: location, floats per
-- vertex, bytes from one vertex to the next, bytes before the first.
foreign import javascript unsafe
  "$1.bindBuffer($1.ARRAY_BUFFER, $2); \
  \$1.enableVertexAttribArray($3); \
  \$1.vertexAttribPointer($3, $4, $1.FLOAT, false, $5, $6);"
  attribute :: GL -> Buffer -> Int -> Int -> Int -> Int -> IO ()

-- | A texture from a picture at a URL; dark blue until it has loaded.
foreign import javascript unsafe
  "const t = $1.createTexture(); \
  \$1.bindTexture($1.TEXTURE_2D, t); \
  \$1.texImage2D($1.TEXTURE_2D, 0, $1.RGBA, 1, 1, 0, $1.RGBA, $1.UNSIGNED_BYTE, new Uint8Array([20, 40, 90, 255])); \
  \const img = new Image(); \
  \img.onload = () => { \
  \  $1.bindTexture($1.TEXTURE_2D, t); \
  \  $1.texImage2D($1.TEXTURE_2D, 0, $1.RGBA, $1.RGBA, $1.UNSIGNED_BYTE, img); \
  \  $1.generateMipmap($1.TEXTURE_2D); \
  \  $1.texParameteri($1.TEXTURE_2D, $1.TEXTURE_MIN_FILTER, $1.LINEAR_MIPMAP_LINEAR); \
  \}; \
  \img.src = $2; \
  \return t;"
  loadTexture :: GL -> JSVal -> IO Texture

foreign import javascript unsafe "$1.bindTexture($1.TEXTURE_2D, $2)" bindTexture :: GL -> Texture -> IO ()

-- | Clears the whole canvas to black, and turns on the depth test.
foreign import javascript unsafe
  "$1.viewport(0, 0, $1.drawingBufferWidth, $1.drawingBufferHeight); \
  \$1.clearColor(0, 0, 0, 1); \
  \$1.enable($1.DEPTH_TEST); \
  \$1.clear($1.COLOR_BUFFER_BIT | $1.DEPTH_BUFFER_BIT);"
  clearScreen :: GL -> IO ()

-- | What the vertices make.
newtype Mode = Mode Int

points, lines, lineStrip, triangles :: Mode
points = Mode 0
lines = Mode 1
lineStrip = Mode 3
triangles = Mode 4

-- | Draws vertices: what they make, the first, how many.
drawArrays :: GL -> Mode -> Int -> Int -> IO ()
drawArrays gl (Mode m) = drawArraysJS gl m

foreign import javascript unsafe "$1.drawArrays($2, $3, $4)" drawArraysJS :: GL -> Int -> Int -> Int -> IO ()
