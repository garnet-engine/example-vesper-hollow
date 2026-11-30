require "./shell"
require "./smoke"
{% if flag?(:darwin) %}
  # GLFW's joystick mappings miss many controllers on macOS; read pads
  # through SDL3 there (bundled with the app).
  require "garnet-platform-glfw/sdl_gamepads"
{% end %}
include Garnet::Prelude

# The Final Toll on the desktop: one World driven by `Garnet::DefaultPlugins`,
# `Garnet::Storage`, and the game's pure ECS plugins (`Soundscape`,
# `VesperHollow`, `Shell`, and optional `Smoke`).
smoke = Hollow::Smoke.from_env
world = World.new
# Settings live in ~/Library/Application Support/Vesper Hollow (or the
# platform equivalent); scripted runs keep theirs in the capture directory.
storage = Garnet::Storage.new("Vesper Hollow", root: smoke.try(&.directory))
Hollow::Settings.migrate_file(storage.path("settings.json"))
world.add_plugin(storage)
settings = Hollow::Settings.new(world.resource(Garnet::Settings))
width, height = settings.resolution
world.add_plugins(
  Garnet::DefaultPlugins.new(
    project_dir: __DIR__,
    title: "The Final Toll",
    width: width,
    height: height,
    clear_color: Garnet::Color.new(0_f32, 0_f32, 0_f32, 1_f32),
    capture_from_env: smoke.nil?,
    # Collect between frames (and after each expedition), not mid-frame.
    gc_policy: GCPolicy.new,
  ).replace(
    Input::Plugin,
    # Pads join by pressing Start (`VesperHollow#party`); until then they can't
    # drive the menus.
    Input::Plugin.new(Hollow::Bindings.map, :frame, auto_assign_gamepads: false,
      global_devices: :keyboard_and_seated)
  )
)
world.add_plugin(Hollow::Soundscape.new)
world.add_plugin(Hollow::VesperHollow.new(smoke.try(&.seed) || ENV["VESPER_SEED"]?.try { |value| Hollow::Menu.parse_seed(value) } || Random.rand(Int64::MAX)))
world.add_plugin(Hollow::Shell.new)
smoke.try { |plugin| world.add_plugin(plugin) }
world.run
