# tributaries-newton

A Tributaries sink in Swift: each person's (x, y) is a root zᵢ of f(z) = ∏(z − zᵢ),
and the view draws its Newton fractal live on the GPU, each basin in its root's ID
color. The `NewtonComponent` library is what the shared app (tributaries-app) uses;
the `newton` executable shows each instance in a window of its own. See `README.md`
for running it.

The first part of this file covers this project. The second part,
"Building a Tributaries component", is copied unchanged from
`templates/component/CLAUDE.md` in the protocol repo,
<https://github.com/nklein/tributaries-proto>: the protocol rules every component
must follow. When the two disagree, the `.proto` files win; point out the conflict.

Use SwiftPM, not an Xcode project: `swift build`, `swift test`, and
`swift run newton --registry localhost:5700`. The protocol plumbing is
`TributariesKit`, and the shared visualizer pieces `TributariesUI`, both from
<https://github.com/nklein/tributaries-swift-kit> (its `develop` branch). It brings the
generated protocol code from the Buf Schema Registry's Swift registry, which
`.swiftpm/configuration/registries.json` names. To pick up kit changes, run
`swift package update tributaries-swift-kit`.

## Layout

```
Sources/
  NewtonCore/          no UI, no GPU, and no gRPC, so it's all testable
    Settings.swift     NewtonSettings, ViewRect, Shading, hex colors
    Roots.swift        which roots to draw: by ID order, up to max_roots
    Viewport.swift     the home view fitted to a window; affine maps
    Params.swift       the shader's uniforms, and newtonBasin, the method on the CPU
  NewtonComponent/     the library, for macOS and iOS
    Component.swift    makeNewtonSpec(surfaces:), its schema, and NewtonSink
    NewtonState.swift  roots, settings, and pan/zoom/rotate, behind one lock
    Shader.swift       the Metal source, compiled at run time
    Renderer.swift     the MTKView delegate: one triangle per frame
    MetalView.swift    MTKView as NSViewRepresentable or UIViewRepresentable
    NewtonView.swift   the SwiftUI view: Metal behind, gestures in front
  Newton/              the executable, macOS only
    main.swift         command line, logging, the app without a bundle, and --demo
Tests/                 one directory per target
```

## Rules

### Components never see gRPC or protobuf

Nothing here imports `GRPCCore`, `GRPCNIOTransportHTTP2`, or the generated
`Nklein_TributariesProto_*` modules: that's all in `TributariesKit`. `NewtonSink`
implements the kit's `Sink`. `NewtonCore` imports neither the kit nor any UI framework.

### Surfaces, not windows

The sink shows `NewtonView` with `surfaces.show(...)` as a `.content` surface and
removes it on exit; it never makes a window. The executable passes `TributariesUI`'s
`WindowSurfaceHost`; the shared app shows a tab. Basin colors come from
`TributariesUI.IDColor`, and pan, zoom, and rotate from `ViewTransform`. The shader
takes a general affine pixel-to-plane map, so a rotated view needs nothing more.
`NewtonComponent` uses no AppKit or UIKit in its API, so it builds for iOS: check with
`xcodebuild -scheme NewtonComponent -destination 'generic/platform=iOS' build`.

### Threads

| Thread | Does | Never |
|---|---|---|
| Kit's upstream task, via `receive` | Overwrites the roots in `NewtonState` | Queues frames or touches Metal |
| Render loop (`MTKView` draw, at display refresh) | Reads the state, builds uniforms, draws | Awaits the network |
| Kit's control calls | Set state under the lock and return | Wait for a frame to finish |

### Coordinates

A root is zᵢ = x + iy, straight from the input. The home view (`view`) fits the window,
centered, with square pixels, and y_min at the **top**: y goes down the screen as in
the unit square every other window uses, so positions from `dots` through a linear
adapter aren't mirrored. The window's pan, zoom, and rotation (`NewtonState.transform`) are
window state, not configuration; `Reset` and a `Configure` that changes `view` go home.

### The shader

- `NewtonParams` in `NewtonCore/Params.swift` and `Params` in `Shader.swift` must have
  the same layout. `ParamsTests` checks the Swift side's offsets.
- `newtonBasin` is the same method on the CPU in Double. `ShaderTests` runs the real
  shader offscreen and compares the two, pixel by pixel.
- One pass over the roots per step both checks convergence and sums Σ 1/(z − zᵢ).
  Two passes ran at about 34 fps at 1080p with 20 roots on a MacBook Air; one runs at
  50–60.

### Things learned the hard way

- **SwiftUI gestures don't reach a view under an `NSViewRepresentable`.** So the
  `MTKView` takes no hits, and a clear SwiftUI view in front of it has the gestures.
- **`swift build` doesn't compile `.metal` files.** The shader is a string, compiled
  with `makeLibrary(source:)` when the first view appears.
- **The kit fills in a nested object's defaults only if the object is there.** So
  `view` defaults to `{}`, and `GetConfiguration` shows every edge.

---

# Building a Tributaries component

This project is a **Tributaries component**: a small program that takes in and/or emits streams of numbers over gRPC. The protocol is defined in the `tributaries-proto` module (`buf.build/nklein/tributaries-proto`, package `tributaries.v1`). Generate code from those `.proto` files; never hand-write message types or edit the generated code.

The `.proto` files and their comments are the source of truth. If anything here disagrees with them, follow the `.proto` files and point out the conflict.

## What to implement

A component has three gRPC services to serve and one to call.

1. **`FactoryService`** (serve one per port)
   - A process may host several factories, such as a library of adapter types, behind one `FactoryService`. Every request carries `factory_name`, matching a `FactoryInfo.name`. Route by it, and answer unknown names with `NOT_FOUND`. Even a process with one factory must check it.
   - Factory names must be unique within the process.
   - `Describe` returns the named factory's `FactoryInfo`: name, description, `max_instances` (omit for unbounded), `input` port (omit for sources), `output` port (omit for sinks), and `upstreams` bounds (omit for the default: one if there is an input, zero otherwise).
   - `CreateInstance` creates an instance in the paused state and returns its `instance_id`, `control_endpoint`, and `data_endpoint` (empty for sinks).

2. **Registration** (call, don't serve)
   - At startup, after `FactoryService` is listening, call `RegistryService.RegisterFactory` on the control plane once per factory, each with its own `FactoryInfo` and the same factory endpoint. Keep each returned `factory_id`.
   - On clean shutdown, call `UnregisterFactory` for each factory, then exit every instance.
   - Take the control plane's endpoint as configuration, such as a command-line flag or an environment variable. Don't hard-code it.

3. **`InstanceService`** (serve)
   Choose one layout and keep it consistent:
   - **Shared:** one server for all instances, routing each call by `instance_id`. `control_endpoint` is the same for every instance.
   - **Per instance:** one server (one port) per instance, each with its own `control_endpoint`.
   Instance IDs must be unique across every factory that shares the endpoint. Either way, check `instance_id` on every call, and answer unknown IDs with `NOT_FOUND`.

4. **`StreamService`** (serve, if the component has an output)
   - `Subscribe` streams this instance's output frames to one subscriber until it disconnects or the instance exits. Any number of subscribers may be connected at once.
   - Keep a record of each open stream, for `GetStatus`: the request's `subscriber_instance_id`, the peer address gRPC reports, and when it started. Remove it when the stream ends.
   - Send the response headers (initial metadata) as soon as the stream is accepted, before the first frame. A subscriber counts as connected once headers arrive, so a paused instance, which sends no frames, still shows its subscribers as `CONNECTED`.
   - When this instance subscribes to its own upstreams, set `subscriber_instance_id` to its own ID. Report an upstream as `CONNECTED` once its response headers arrive.
   - The shared-versus-per-instance choice applies here too. `data_endpoint` may equal `control_endpoint`.

## Instance behaviour

- **States:** an instance starts `PAUSED`. `Start` sets it to `RUNNING`, `Pause` sets it back to `PAUSED`, and `Exit` sets it to `EXITING` and then removes it. Calls that don't change the state, such as `Start` while running, succeed and do nothing.
- **`Reset`** clears internal state (for example, oscillator phases or filter history) without changing the run state.
- **`Connect`** replaces the *entire* upstream list. Cancel subscriptions to upstreams that are no longer listed, and subscribe to new ones. An empty list disconnects. Reject a list whose length is outside the `upstreams` bounds, or whose `Upstream.port` doesn't match this component's `input` port, with `INVALID_ARGUMENT`.
- **`Configure`** takes a JSON object that replaces the *entire* configuration; omitted fields revert to defaults. Accept it in any state except `EXITING`, and apply it while running without restarting, such as at the start of the next compute step. Parse and validate it before changing anything; reject invalid JSON, or configuration that fails the component's own schema, with `INVALID_ARGUMENT`, leaving the old configuration in place.
- **`GetStatus`** reports the run state; each upstream from the last `Connect`, in order, with whether its subscription is `CONNECTED` or `CONNECTING` (including waiting to retry) and when its last frame arrived; the entry count of the last output frame; and every open subscriber stream.
- **`GetConfiguration`** returns the configuration in effect, as a JSON object with defaults filled in, so that a UI can show it and send it back edited.
- **`configuration_schema`:** if the component has settings, publish a JSON Schema for them in `FactoryInfo`, with `minimum`, `maximum`, `enum`, `default`, and `description` where they apply. Keep it in sync with what `Configure` accepts.
- **`Exit`** responds first, then ends the instance's subscriber streams, cancels its upstream subscriptions, and frees its resources.
- **`max_instances`:** refuse a `CreateInstance` that would exceed it with `RESOURCE_EXHAUSTED`.
- **While paused:** emit no frames. Keep upstream subscriptions open, and keep only the latest input frame, so that work resumes on fresh data.
- If an upstream stream fails, keep the last input you received and retry with backoff. A failed or silent upstream is **not** the same as an empty frame.

## Frames

Every frame must satisfy the following:

- **Complete snapshot.** A frame lists every entry that exists *now*. An ID that is missing from a frame is gone. Never send partial or delta frames.
- **`payload` is always set**, even when the list is empty. An empty list means "nothing is there", such as a distance adapter with no one in view.
- **`seq`** increases by one per frame emitted by an instance. **`time`** is when the data was true (for example, the camera capture time), not when the frame was sent.
- **Stable IDs.** Keep an entity's `Key.value` unchanged for as long as it exists. Pass input IDs through unchanged unless the component's purpose is to create new ones.
- **Values:** each entry has exactly `dimension` values, as declared by the port.
- **Pairs:** `KEY_KIND_PAIR_SYMMETRIC` lists each unordered pair once, with `a.value <= b.value`, and sets `PairedEntryList.symmetric = true`. `KEY_KIND_PAIR_ASYMMETRIC` lists `(a, b)` and `(b, a)` separately.
- **Self-pairs:** a component that makes pairs from single entities, such as a distance adapter, includes `(a, a)` for each entity, such as a distance of 0. That way one entity alone gives a one-entry frame rather than an empty one, which would say nobody is there.
- **Appearing and disappearing entities:** compare the IDs in consecutive input frames. Create state for new IDs, and delete state for missing ones.
- **Validation:** run a protovalidate library on incoming and outgoing messages when one exists for this language. Drop an invalid incoming frame, log it, and keep the previous one.

## Concurrency: never block, keep only the latest

Use this language's idiomatic tools (threads, tasks, goroutines, async, actors, and so on), but keep this structure:

- **Inputs.** Give each upstream its own receiving task. It writes each frame into a **single-slot "latest" holder** for that upstream, overwriting whatever is there. Never queue input frames.
- **Compute.** The model or adapter loop reads the latest input or inputs, steps forward, and publishes one output frame. It must never wait on the network. A model with its own time step, such as an ODE integrator, runs on its own clock and uses whatever input is latest. A pure adapter may instead run once per new input frame.
- **Outputs.** Give each subscriber its own **single-slot "latest" holder** and its own sending task. Publishing a frame overwrites every subscriber's slot and returns immediately. Each sending task sends whatever is in its slot when the previous send finishes. A slow subscriber skips frames and never slows the compute loop or other subscribers.
- **No unbounded buffers anywhere.** If a buffer can grow, it is a bug.
- Control RPCs (`Start`, `Pause`, `Reset`, `Connect`, `Configure`, `Exit`) must return promptly. Signal the compute loop; don't wait for it to finish a step.
- Use gRPC's non-blocking or async APIs where the language has them. Where it doesn't, isolate blocking calls in their own threads so they can only stall themselves.

## Drawing IDs

A component that draws IDs, such as a visualizer, colors each one as every other
component does, so that an ID looks the same in every window. In HSV, the hue is the
CRC-32 (the zlib and PNG one) of the ID's UTF-8 bytes, mod 360, in degrees; the
saturation is 0.65; and the value is 0.95. Test that `d1` gives `#f28f55`, `w1`
gives `#89f255`, and `w2` gives `#55d8f2`. See "Colors" in the protocol's README.

## Errors

Use standard gRPC status codes: `NOT_FOUND` for an unknown `instance_id`, `INVALID_ARGUMENT` for bad requests or port mismatches, `RESOURCE_EXHAUSTED` for the instance limit, and `FAILED_PRECONDITION` for calls that are invalid in the current state, such as anything except `GetStatus` while `EXITING`. See <https://grpc.io/docs/guides/status-codes/>.

## Done means

- The component registers with a control plane, and `Describe` returns accurate ports and bounds.
- Two subscribers, one of them artificially slow, both receive frames, and the fast one isn't slowed down.
- Entities appear and disappear correctly when IDs come and go, including the transition to an empty frame.
- `Pause`, `Start`, `Reset`, `Connect` (including rewiring while running), `Configure` (including while running), and `Exit` behave as described above.
- `GetStatus` shows an upstream as `CONNECTING` while it's unreachable and `CONNECTED` once it's back, and lists subscribers as they come and go.
