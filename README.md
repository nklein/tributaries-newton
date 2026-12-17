# tributaries-newton

A [Tributaries](https://github.com/nklein/tributaries-proto) sink, in Swift, that
treats each person's position as a root zᵢ of f(z) = ∏(z − zᵢ) and draws its
[Newton fractal](https://en.wikipedia.org/wiki/Newton_fractal) live on the GPU. As
people move, the picture morphs. Each root's basin, the points from which Newton's
method reaches it, is in that person's ID color, so it matches every other window.

Each pixel starts at its own z and steps with the logarithmic derivative, so the
polynomial is never expanded:

    z ← z − (Σᵢ 1/(z − zᵢ))⁻¹

It stops when it comes within `tolerance` of a root, and is darker the more steps it
took. Nobody in view leaves the background. One person makes the whole screen one
color, because f is then linear. Two people on top of each other make a double root,
which converges slowly and shows as darker basins.

| Factory | Kind | Input | Output |
|---|---|---|---|
| `newton-fractal` | sink | single/2 | |

Inputs are expected in about [−1, 1]², such as a camera's [0, 1]² through a linear
adapter, or `dots` through one.

## Running it

You need macOS 15 or later and Xcode or its command-line tools. You don't need an Xcode
project: it's a Swift package.

```sh
swift run newton --registry localhost:5700
```

The first build downloads the dependencies, including
[tributaries-swift-kit](https://github.com/nklein/tributaries-swift-kit) and the
generated protocol code from the Buf Schema Registry. SwiftPM warns that the Buf
archives are "not signed". That's expected: the BSR doesn't sign them.

| Flag | Environment variable | Default |
|---|---|---|
| `--registry` | `TRIBUTARIES_REGISTRY` | `localhost:5700` |
| `--listen` | `TRIBUTARIES_LISTEN` | `[::]:0` (any free port) |
| `--advertise-host` | `TRIBUTARIES_ADVERTISE_HOST` | `localhost` |
| `--log-level` | `TRIBUTARIES_LOG_LEVEL` | `info` |
| `--demo N` | | Don't serve: one window with N drifting roots. Click to add one. Logs the frame rate. |

Each instance opens its own window. Drag or scroll with two fingers on a trackpad to
pan; pinch, or turn a mouse wheel, to zoom about the pointer; twist two fingers to
rotate; and double-click to go back to the home view. Ctrl-C, or Quit from its menu,
unregisters the factory and closes every window.

It is also a library, `NewtonComponent`, which
[tributaries-app](https://github.com/nklein/tributaries-app) shows as a tab on macOS
and iPadOS: `makeNewtonSpec(surfaces:)` gives the factory.

## From the tributaries-ctrl REPL

```ts
const [walk, newton] = await registry.createInstances(["random-walk", "newton-fractal"], 30)
await walk.configure({ count: 5 })
await newton.connect(walk)
await newton.configure({ view: { x_min: 0, x_max: 1, y_min: 0, y_max: 1 } })  // random-walk's square
await Promise.all([walk.start(), newton.start()])
```

## Configuration

| Setting | Default | |
|---|---|---|
| `view` | `{x_min: -1.25, x_max: 1.25, y_min: -1.25, y_max: 1.25}` | The home view, in input coordinates, with y_min at the top. The whole rectangle shows, centered. |
| `max_iterations` | 40 | Newton steps per pixel, 1 to 256. |
| `tolerance` | 0.001 | Distance from a root, in view units, at which a pixel has converged. |
| `max_roots` | 32 | The most people drawn, 1 to 64. Past that, the first by ID order are drawn, with a warning. |
| `shading` | `smooth` | `flat`, `iterations` (bands), or `smooth`. |
| `background` | `#000000` | For an empty view and for pixels that don't converge. |
| `show_roots` | true | A small dot at each person's position. |
| `resolution_scale` | 1 | Render size relative to the window, 0.25 to 2, for weaker GPUs. |

When paused, the picture holds still. Reset forgets everyone and goes back to the home
view. Panning, zooming, and rotating are the window's own, not configuration.

At about 10⁵× zoom on [−1, 1]², the GPU's `float` runs out of precision.

## Layout

```
Sources/
  NewtonCore/       settings, roots, the view's fit, and the shader's uniforms: no UI, no GPU
  NewtonComponent/  the component: its spec, the sink, and the Metal view (macOS and iOS)
  Newton/           the standalone app: the command line, and a window per instance
Tests/              one directory per target
```

`swift test` runs the tests. They include running the shader offscreen and comparing
it with the same method on the CPU.
