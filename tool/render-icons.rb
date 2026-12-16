# Run with Ruby, Inkscape and ImageMagick. All exports share the same SVG paths.
require 'tmpdir'
require 'json'

Dir.chdir File.expand_path('..', __dir__)

def run(*args)
  system(*args, exception: true)
end

def render(svg, target)
  File.write("#{target}.svg", svg)
  run 'inkscape', "#{target}.svg", '-w', '2048', '-o', "#{target}.png"
end

def png(source, size, target, opaque: false)
  format = opaque ? 'PNG24' : 'PNG32'
  run 'magick', "#{source}.png", '-resize', "#{size}x#{size}", '-strip', "#{format}:#{target}"
end

def ico(source, sizes, target)
  run 'magick', "#{source}.png", '-define', "icon:auto-resize=#{sizes.join(',')}", target
end

def tile(mark, inset, radius, scale)
  side = 100 - inset * 2
  offset = (100 - scale * 100) / 2
  inner = mark[/<defs>.*(?=<\/svg>)/m]
  <<~SVG
    <svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100">
      <defs>
        <radialGradient id="navy" cx=".32" cy=".04" r="1.1">
          <stop stop-color="#204455"/>
          <stop offset=".55" stop-color="#112936"/>
          <stop offset="1" stop-color="#091822"/>
        </radialGradient>
      </defs>
      <rect x="#{inset}" y="#{inset}" width="#{side}" height="#{side}" rx="#{radius}" fill="url(#navy)"/>
      <g transform="translate(#{offset} #{offset}) scale(#{scale})">#{inner}</g>
    </svg>
  SVG
end

# Render monochrome template images so AppKit can adapt to the menu bar tint.
# The connected state cuts the original three curves out of a solid shield.
def menu_icons(mark, dir)
  shield = mark.match(/<path fill="none".*?\/>/m)[0].sub('url(#rim)', 'black')
  curves = mark.match(/<g fill=.*?<\/g>/m)[0].gsub('#81ebdf', 'black').sub('".52"', '".85"')
  %w[FortisTray FortisTrayConnected].each do |name|
    folder = "macos/Runner/Assets.xcassets/#{name}.imageset"
    Dir.mkdir(folder) unless Dir.exist?(folder)
    art = if name == 'FortisTrayConnected'
            shield.sub('fill="none"', 'fill="white"').sub('stroke="black"', 'stroke="white"') + curves
          else
            (shield + curves).gsub('black', 'white')
          end
    source = File.join(dir, name)
    render %(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="100" height="100"><rect width="100" height="100"/>#{art}</svg>), source
    images = [1, 2].map do |scale|
      file = scale == 1 ? "#{name}.png" : "#{name}@2x.png"
      size = 18 * scale
      run 'magick', '-size', "#{size}x#{size}", 'xc:black', '(', "#{source}.png",
          '-resize', "#{size}x#{size}", '-alpha', 'off', ')', '-compose', 'CopyOpacity',
          '-composite', '-strip', "PNG32:#{folder}/#{file}"
      raise "Invalid tray transparency" unless IO.popen(['magick', 'identify', '-format', '%[opaque]', "#{folder}/#{file}"], &:read) == 'False'
      {idiom: 'mac', scale: "#{scale}x", filename: file}
    end
    catalog = {images: images, info: {author: 'xcode', version: 1},
               properties: {'template-rendering-intent' => 'template'}}
    File.write("#{folder}/Contents.json", JSON.pretty_generate(catalog) + "\n")
  end
end

Dir.mktmpdir do |dir|

  mark = File.read('assets/fortis_mark.svg')
  # Keep the shield silhouette and give the curves contrast on light desktops.
  unless ARGV.include?('--menu-only')
    mac = File.join(dir, 'mac')
    render mark.sub('fill="none"', 'fill="#102633"'), mac
    Dir['macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_*.png'].each do |path|
      png mac, Integer(path[/_(\d+)\.png$/, 1]), path
    end
  end
  next if ARGV.include?('--mac-only')

  menu_icons(mark, dir)
  next if ARGV.include?('--menu-only')
  glyph, apple, desktop = %w[glyph apple desktop].map { |name| File.join(dir, name) }
  render mark, glyph
  render tile(mark, 0, 0, 0.74), apple
  render tile(mark, 1, 23, 0.74), desktop
  png glyph, 256, 'assets/fortis_mark.png'
  [1, 2, 3].each do |density|
    suffix = density == 1 ? '' : "@#{density}x"
    png glyph, 96 * density, "ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage#{suffix}.png"
  end
  ico glyph, [16, 24, 32, 48, 64], 'assets/fortis_tray.ico'
  ico desktop, [16, 24, 32, 48, 64, 128, 256], 'windows/runner/resources/app_icon.ico'
  Dir['ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-*.png'].each do |path|
    points, density = path.match(/Icon-App-([\d.]+)x[\d.]+@(\d)x/).captures
    png apple, (points.to_f * density.to_i).round, path, opaque: true
  end
  {mdpi: 48, hdpi: 72, xhdpi: 96, xxhdpi: 144, xxxhdpi: 192}.each do |density, size|
    directory = "android/app/src/main/res/drawable-#{density}"
    Dir.mkdir(directory) unless Dir.exist?(directory)
    png glyph, size * 2, "#{directory}/fortis_launch.png"
    png desktop, size, "android/app/src/main/res/mipmap-#{density}/ic_launcher.png"
  end
end
