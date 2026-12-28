This is a plugin for drawing outlines around 3D objects in Godot that aims to cover most use cases at once.
Built and tested in Godot 4.8 by Sithoid, MIT license.

![Outline in the game Cultprits](screenshots/cultprits1.png "Screenshot of the outline in the game Cultprits")

# Why this plugin

Why not just take a shader or a built-in solution? Well, turns out making a clean per-object outline in 3D is a surprisingly tricky task. The simplest and most common techniques are based on expanding vertices, but they can look janky, especially on models with sharp edges. On top of that, meshes can have invisible parts in their textures (Sprite3Ds are the primary example - as far as vertex data is concerned, they are all just big squares). Of course, outlining a Sprite3D is [easy in comparison](https://www.reddit.com/r/godot/comments/18hko1l/outline_shader_for_sprites3d_rough_but_feel_free/): any shader written for Sprite2Ds can be adapted for them, and Billboards are the only case that requires special attention. But those techniques can't be used for models! Are we really doomed to juggle 2 different shaders?

Then Leafshade came up with a nice trick by rendering to a 2D viewport, which [I had used in the past](https://godotshaders.com/shader/fake-stencil-silhouette-outline-object-based-but-without-depth-test/). However, I still can't think of any way to make it work with depth, which means it's only good for X-Ray outlines. Perfect if that's what you're after, but once again not quite on par with what is possible with Sprites.

Thankfully Godot 4.5 exposed the stencil buffer, which is basically a mask to which each object writes its silhouette. This is exactly what we need for this task... but sadly the default "outline" option that the editor gives us in the stencil menu is also vertex-based. And we can't read stencil data in shaders beyond just discarding the fragments outside of the mask, which means we can neither expand that mask for our outline, nor run calculations based on it.

Hitting all of those limitations means that our only option is to directly hack into the rendering pipeline by diving into Godot's Compositor Effects. That's exactly what [David M. Lary did a while ago](https://github.com/dmlary/godot-stencil-based-outline-compositor-effect/), building a great outline effect that for once could be used on any object and respected depth. His work was in turn based on an article by Ben Golus who set out to solve [a similar problem for Unity](https://bgolus.medium.com/the-quest-for-very-wide-outlines-ba82ed442cd9): on top of properly reading stencil, it uses quite a clever jump-flood algorithm for calculating the outline itself.

David Lary's compositor effect outlines objects with pixel-perfect precision, but when I tried using it in my own game, I soon ran into new problems. Mainly those were sorting issues (bleeding through some objects in front, and complete chaos if alpha-blended objects were introduced); as well as lack of any smoothing, and even crashes if MSAA was on. In order to even understand what was going on, I had to hit the Compositor manual, the Vulkan tutorial and all kinds of other resources on rendering (sadly including consulting with AI). The result is a heavily modified and rigorously tested version of that effect which I now want to share with all other Godotters.

I've tried to make this outline versatile enough for any use case; it's heavily optimized so your frames will barely notice, and I've built some additional systems that can make its usage as close to plug-n-play as possible. If you're interested in the technical details, see the "How it works" section below.

# How to use it

## Minimal setup

![Regular demo scene](screenshots/regular_demo.png "Screenshot of the regular demo scene")

**`regular_demo.tscn`** shows the simplest use case for this outline. Run the scene and see how the outline works with different types of surfaces and materials, and with different MSAA settings.

To use the effect in your own project, copy the folder **`stencil_based_outline_compositor_effect`**. Add a Compositor either to your WorldEnvironment, or to your active Camera3D. Then add a new **`StencilBasedOutlineCompositorEffect`** to the list of that Compositor's effects. Then for any node that you want outlined, make that node's material **write to stencil**. That's all!

![Stencil material setup](screenshots/stencil_setup.png "Screenshot of the stencil material setup")

The effect has quite a few settings, here are the ones that are used to tweak the look:

![Effect settings](screenshots/effect_setup.png "Screenshot of the effect settings")

* **Colors:** There is a primary color for the outline, and a secondary one for its outer edge. You can keep both colors the same, but I find that having a slightly darker edge makes for a nice fadeout effect.
* **Thickness:** Outline width in pixels. Make it just 1px - or a hundred if you so choose! Allowing for ridiculously wide outlines is one of the main upsides of the jump-flood approach.
* **Smooth:** The outer edge of the effect has a little bit of anti-aliasing. You can turn this off if you're going for a pixel art aesthetic.
* **Glow:** Lets you add a fadeout gradient that stretches from the given point to the outer edge. At 1, it fades across the entire width of the outline. At 0, "smooth" is applied instead (if it's on).
* **X-Ray:** Turn this on if you want the outline to be visible through solid objects. NOTE: for a full-on X-Ray, nodes that write to stencil should also "write depth fail". Otherwise the newly revealed part of the outline will follow the edges of the objects in front, which is also a valid use case but probably not what you'd expect from x-ray.
* **Tinted:** This is quite a devious checkbox, use it with care. In theory, you can make the outline blend with the world more seamlessly by getting a tint when it's behind a transparent material like colored glass. In practice, the "tinted" mode comes with more limitations because it makes the outline render earlier (in the post-opaque pass). This means you will no longer be able to outline objects that have alpha blend (transparency), and X-Ray will not show through some materials. See the "how it works" section for more details.

The other settings are mostly technical; the code is thoroughly documented, so you can read about them there.

## Interactive setup

![Interactive demo scene](screenshots/interactive_demo.png "Screenshot of the interactive demo scene")

**`interactive_demo.tscn`** shows a setup much closer to a real use case: usually an outline indicates an object you can interact with, so you likely want to be able to turn it on and off for specific nodes in your scene. This is more complicated under the hood, but the setup is just as simple.

First, copy two folders to your project: **`stencil_based_outline_compositor_effect`**, and **`outline_manager`**. Create a plain Node in your main scene and attach an **`OutlineManager`** script to it. It has an export var to hold your **`StencilBasedOutlineCompositorEffect`**: attach one there (or just instantiate a Manager from the demo, it has the effect pre-attached). That's where the effect now permanently lives, and where you can tweak its settings - they are the same as in the minimal setup. You only need one OutlineManager in your project.

If you're not using a **`SignalBus`** singleton, copy mine from the project's scene_scripts folder and add it as an Autoload. If you already have one, add these two signals to it: **`outlined_object_added`** and **`outlined_object_removed`**. Now your Manager doesn't even have to share a scene with the outlined objects; they will communicate through the singleton.

For each node that you want to receive an outline at some point, attach an OutlinedComponent as its child: instantiate an **`OutlinedMeshComponent`** for models, and an **`OutlinedSpriteComponent`** for Sprite3Ds. The neat part is that both will recursively search for children, so you can have groups of multiple Sprites or Meshes treated as a single object. And yes, it can handle Billboards too!

![Component setup](screenshots/component_setup.png "Screenshot of the component setup")

Each of those components has two main functions: **`show_outline()`** and **`hide_outline()`**. Address them on any trigger you want (mouse hover, focus, character approach, etc - that part is beyond the scope of this plugin and should be handled by a different Component, or by the sprite/model itself). The demo project just uses key inputs. That's it, components and the manager will handle the rest!

One quirk to be aware of: if you're using ShaderMaterials on any of the objects you want to outline, those materials should write to alpha, even if it's just **`ALPHA = 1.0`**. Without that, an object will still receive an outline but its surface will become invisible. This has to do with the way MeshComponents swap materials in order to start writing to stencil. 

# How it works

This part will get technical, but if you're into Compositor Effects, you'll probably like it (or point out my oversights - the Compositor is hard!).

The main issue with sorting outlines is that there are two separate render passes in Godot: one for opaque materials, and then one for the transparent ones. If we put the outline into the post-opaque pass, we don't yet have data about all objects in the scene, and a later pass can rewrite part of what we do (that's what the "tinted" mode does and what causes its limitations). If we put it into the post-transparent pass, the blend is already mixed, and we have to run our own depth tests if we want to influence sorting. Still, the latter is more versatile, so "post-transparent" it's the primary mode for this outline.

There are 3 render passes in the Compositor pipeline, same as in David Lary's original version. The first draw pass reads stencil and copies it onto a texture. The main change here is accounting for the fact that when MSAA is on, there are multiple depth textures, and the resolved one doesn't have the stencil data. So we pick one of the unresolved ones, and early fragment tests make sure everything that failed is discarded as early as possible.

The second compute pass is the jump-flood algorithm from Ben Golus' original proposal - this is how we expand the mask to trace the outline. It takes our stencil output texture and another texture and "ping-pongs" between them a few times, writing updated data back and forth. There's a neat hacky trick in this version: instead of writing into 3 channels of an RGB texture, we pack both coordinates of the jump-flood seed into a single int. This makes the textures tiny, saving about 50 Mb VRAM!

The "draw outline" shader is the one that changed the most. First, I changed it from a compute pass to a draw pass - after all, we need that blend state if we want anything other than bright clear-color pixels. Then I attached depth here as well, because it's not enough to hide the occluded part of the *object*: the outline *itself* needs to know when it should be hidden. Then there's a huge branching "if" that tries to cover every case: with different settings, with MSAA on and off, with the effect in the post-opaque pipeline or in the post-transparent one. And since different modes can also introduce gaps at the edges of the object, there are also a few ways to smoothen them out (like taking another stencil test from the same depth texture, but with an inverted mask).

One last trick in the draw shader is adding a depth bias: when testing depth, we pretend that the outlined object is slightly closer than it really is. This helps prevent z-fighting with the ground and other nearby objects, and in general slightly improves sorting.

For the manager part, it's pretty straightforward: every object with a regular material turns that material's stencil writing on, sprites create themselves a new Material that does it, and for ShaderMaterials we don't want to mess with the shader itself, so we just swap it with a dud and put the old one into "next pass". The textures are shared so it doesn't bloat the memory too much, and the old materials are safely stored.

The manager then grabs the AABB boxes from the outlined objects and limits the effect to that particular rectangle on the screen to avoid extra work - the same concept as using a Viewport. It also disables the effect when nothing is outlined, which helps save frames... not that it's a concern, because after all optimizations the calculations can take as little as 0.2-0.5 ms. Feel free to turn on the debug mode and see the timestamps in the Visual Debugger - the footprint is tiny!

![Debugger output](screenshots/footprint.png "Screenshot of the debugger output")

# Possible impovements

* I haven't implemented the Sobel smoothening from Ben Golus' original proposal. This would have to be a separate compute pass and would enlarge the needed textures, but in my opinion the current options (a quick "smoothstep" or glow) look good enough. 
* You could add another compute pass to clear only the working area ("focus rect") instead of clearing the full-screen texture, but that would bring diminishing returns, the effect is blazing fast at this point.
* You could also try & figure out how to iron out the remaining quirks, primarily with the shader materials that don't write to alpha, and with transparent objects in the post-opaque pass. Not sure if they are worth the trouble though: the effect is now versatile enough to allow for all kinds of workarounds.
* Perhaps the depth bias can be improved by passing a camera projection along with z-shift and making it use world coordinates. Worth looking into if you can't get the variable quite right for your use case.
* Perhaps more communication between the Manager and the Components? For example, for now the Components have no way of turning X-Ray on and off because they don't know if they're supposed to write depth fail. Although I don't expect both modes to coexist in one project, so that line can probably be just edited in. You would also need to rewrite signals if you need different outlines: in that case you'll have several Managers, each applying its own copy of the effect.
* More visual options? In theory nothing is preventing you from writing a fancier gradient or even a texture onto this outline, it will just require feeding more data to the draw shader.

Other than that... it just works? After all these years, I feel like my quest for an outline that would behave like I intuitively expect it to is finally over!

![Outline in the game Cultprits](screenshots/cultprits2.png "Screenshot of the outline in the game Cultprits")
[*Wishlist Cultprits!*](https://store.steampowered.com/app/3348260/Cultprits/)
