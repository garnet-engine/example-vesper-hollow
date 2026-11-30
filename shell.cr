require "garnet-engine/desktop"
require "./app"
require "./sound"
require "./display"

module Hollow
  # Scene-entity tag identifying a raycaster presentation quad managed by `Shell`.
  struct PaneSurface < Garnet::Component
    getter kind : Symbol
    getter index : Int32

    def initialize(@kind : Symbol, @index : Int32 = 0)
    end
  end

  # Resource holding the streaming GPU textures backing `PaneSurface` entities.
  class PaneTextures
    getter panes = [] of Garnet::Graphics::StreamingTexture
    property menu : Garnet::Graphics::StreamingTexture? = nil
    property footer : Garnet::Graphics::StreamingTexture? = nil
    property layout : PlayLayout? = nil
  end

  # Desktop presentation and display-settings plugin for `VesperHollow`.
  #
  # Streams each pane's pixels from `RenderSurface` through `PaneTextures` into
  # `PaneSurface` scene entities (`MeshDrawable`, `Transform`, `Visibility`)
  # extracted by `Scene::Plugin`. Responds to `SettingAdjusted` events so display
  # resolution and full-screen sizing stay decoupled from menu and audio logic.
  #
  # Systems:
  # - `hollow.display` (`:startup`): applies initial full-screen size.
  # - `hollow.settings_display` (`:update`, -280): handles `SettingAdjusted` events.
  # - `hollow.layout` (`:prepare_render`, -150): computes `PlayLayout` and updates `RenderSurface`.
  # - `hollow.present` (`:prepare_render`, -50): updates `PaneSurface` entities before `scene.extract`.
  class Shell
    include Garnet::Plugin
    alias G = Garnet::Graphics
    alias SC = Garnet::Scene::Components

    @display = Display.new

    def build(world : Garnet::World) : Nil
      world.resource(PaneTextures) { PaneTextures.new }
      world.schedule.add(:startup, name: "hollow.display") do |w, _|
        apply_fullscreen_size(w, w.resource(Settings))
      end
      world.schedule.add(:update, -280, name: "hollow.settings_display") do |w, _|
        handle_settings(w)
      end
      world.schedule.add(:prepare_render, -150, name: "hollow.layout") { |w, _| layout(w) }
      world.schedule.add(:prepare_render, -50, name: "hollow.present") { |w, _| present(w) }
    end

    def close(world : Garnet::World) : Nil
      dead = [] of Garnet::Entity
      world.query(PaneSurface) { |entity, _| dead << entity }
      dead.each { |entity| world.destroy(entity) unless entity.dead? }
      if textures = world.resource?(PaneTextures)
        textures.panes.clear
        textures.menu = nil
        textures.footer = nil
        textures.layout = nil
      end
    end

    private def handle_settings(world : Garnet::World) : Nil
      settings = world.resource?(Settings) || return
      adjusted = false
      world.events(SettingAdjusted) do |event|
        adjusted = true
        step_resolution(world, settings, event.direction) if event.key == :resolution
      end
      apply_fullscreen_size(world, settings) if adjusted
    end

    private def step_resolution(world : Garnet::World, settings : Settings, direction : Int32) : Nil
      {% unless flag?(:garnet_metal) || flag?(:garnet_backend_metal) %}
        if win = world.resource?(Garnet::Platform::GLFWHost).try(&.window)
          begin
            @display.step(win, settings, direction)
          rescue ex : GLFW::Error
            STDERR.puts "Could not change The Final Toll display: #{ex.message}"
          end
          return
        end
      {% end %}
      current = current_window_size(world) || settings.resolution
      @display.step_size(current, settings, direction)
    end

    private def current_window_size(world : Garnet::World) : Tuple(Int32, Int32)?
      {% unless flag?(:garnet_metal) || flag?(:garnet_backend_metal) %}
        if win = world.resource?(Garnet::Platform::GLFWHost).try(&.window)
          return win.size
        end
      {% end %}
      if viewport = world.resource?(Garnet::App::Viewport)
        w = viewport.window_width.round.to_i
        h = viewport.window_height.round.to_i
        return {w, h} if w > 0 && h > 0
      end
      nil
    end

    # The chosen full-screen resolution, or the desktop's mode for {0, 0}.
    private def apply_fullscreen_size(world : Garnet::World, settings : Settings) : Nil
      size = settings.fullscreen_resolution
      world.resource?(Garnet::App::Window).try &.fullscreen_size = (size == {0, 0} ? nil : size)
    end

    # Sizes the gameplay panes for this frame's window (`PlayLayout`).
    private def layout(world : Garnet::World) : Nil
      surface = world.resource?(RenderSurface) || return
      game = world.resource?(Game) || return
      if size = current_window_size(world)
        surface.output_size = size
      end
      viewport = world.resource?(Garnet::App::Viewport) || return
      width, height = viewport.target_width, viewport.target_height
      return unless width >= 2 && height >= 3
      pane_layout = PlayLayout.new(width, height, game.hunters.size)
      world.resource(PaneTextures).layout = pane_layout
      surface.play_size = pane_layout.view_size
    end

    private def pane_entity(world : Garnet::World, kind : Symbol, index : Int32, name : String) : Garnet::Entity
      found = nil.as(Garnet::Entity?)
      world.query(PaneSurface) do |entity, tag|
        if tag.kind == kind && tag.index == index
          found = entity
          break
        end
      end
      found || world.spawn(Garnet::Name.new(name), PaneSurface.new(kind, index), SC::Transform.new, SC::Visibility.new(false))
    end

    # Updates the `PaneSurface` scene entities. Gameplay fills the window: one
    # pane per hunter above the shared footer, sized by `PlayLayout` in
    # render-target pixels. Menus and cinematics show one 480 x 270 pane,
    # letterboxed.
    private def present(world : Garnet::World) : Nil
      surface = world.resource?(RenderSurface) || return
      settings = world.resource?(Settings) || return
      textures = world.resource(PaneTextures)
      viewport = world.resource?(Garnet::App::Viewport)
      scale = viewport.try(&.scale) || 1_f32
      logical_width = viewport.try(&.logical_width) || View::W.to_f32
      logical_height = viewport.try(&.logical_height) || View::H.to_f32
      smooth = G::Sampler.new(settings.smooth ? G::Filter::Linear : G::Filter::Nearest)
      pane_layout = textures.layout
      playing = surface.playing_panes? && pane_layout && pane_layout.panes.size == surface.pane_count
      count = playing ? surface.pane_count : 0
      pixel_width, pixel_height = surface.play_size
      if textures.panes.first?.try { |texture| {texture.width, texture.height} != {pixel_width, pixel_height} }
        textures.panes.clear
      end
      while textures.panes.size < count
        textures.panes << G::StreamingTexture.new(pixel_width, pixel_height)
      end

      # Ensure gameplay pane entities exist and sync visibility & quads.
      count.times { |i| pane_entity(world, :play, i, "pane #{i + 1}") }
      world.query(PaneSurface) do |entity, tag|
        next unless tag.kind == :play
        i = tag.index
        visible = i < count
        update(entity, SC::Visibility.new(visible))
        next unless visible && pane_layout
        textures.panes[i].update(surface.panes[i]) if surface.drawing?
        place(entity, pane_layout.panes[i], scale)
        update(entity, G::Components::MeshDrawable.new(G::Drawing::QUAD, G::Material.new(textures.panes[i].region, smooth)))
      end

      footer_texture = textures.footer ||= G::StreamingTexture.new(PlayLayout::FOOTER_WIDTH, PlayLayout::FOOTER_HEIGHT)
      footer = pane_entity(world, :footer, 0, "footer")
      update(footer, SC::Visibility.new(!!playing))
      if playing && pane_layout
        footer_texture.update(surface.footer.pixels) if surface.drawing?
        place(footer, pane_layout.footer, scale)
        # The status bar is text and icons: keep it crisp.
        update(footer, G::Components::MeshDrawable.new(G::Drawing::QUAD, G::Material.new(footer_texture.region, G::Sampler.new(G::Filter::Nearest))))
      end

      menu_texture = textures.menu ||= G::StreamingTexture.new(View::W, View::H)
      menu = pane_entity(world, :menu, 0, "screen")
      update(menu, SC::Visibility.new(!playing))
      return if playing
      menu_texture.update(surface.panes[0]) if surface.drawing? && surface.panes[0]?.try(&.size) == View::W * View::H * 4
      # Letterbox the 480 x 270 canvas inside the window.
      fit = {logical_width / View::W, logical_height / View::H}.min.to_f32
      fit = 1_f32 unless fit > 0
      left, top = (logical_width - View::W * fit) / 2, (logical_height - View::H * fit) / 2
      update(menu, SC::Transform.new(x: left, y: top, scale_x: View::W * fit, scale_y: View::H * fit))
      update(menu, G::Components::MeshDrawable.new(G::Drawing::QUAD, G::Material.new(menu_texture.region, smooth)))
      surface.set_menu_rect(left, top, fit)
    end

    # Places *pane* over *area*, given in render-target pixels.
    private def place(pane : Garnet::Entity, area : PlayLayout::Area, scale : Float32) : Nil
      update(pane, SC::Transform.new(x: area.left / scale, y: area.top / scale,
        scale_x: area.width / scale, scale_y: area.height / scale))
    end

    # Sets *component* on *pane* when it changed, so unchanged panes keep
    # their extraction cache.
    private def update(pane : Garnet::Entity, component : T) : Nil forall T
      pane << component unless pane[T]? == component
    end
  end
end
