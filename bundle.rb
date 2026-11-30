# Packages a built executable as "The Final Toll.app". `garnet bundle` does
# the work from garnet.project.json: Info.plist, native libraries and
# license notices for every shard in the dependency graph. Art is compiled
# into the executable, so no assets are copied.
abort "usage: ruby bundle.rb EXECUTABLE OUTPUT.app" unless ARGV.size == 2
garnet = File.expand_path("../scripts/garnet", __dir__)
exec garnet, "bundle", "--project", __dir__, "--executable", ARGV[0], "-o", ARGV[1]
