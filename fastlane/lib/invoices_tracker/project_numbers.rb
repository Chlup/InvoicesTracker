# frozen_string_literal: true

require_relative "build_settings"
require_relative "release"

module InvoicesTracker
  # Reads the version and the build of the app out of a project file itself, for
  # a commit that is not checked out, where `xcodebuild -showBuildSettings`,
  # which BuildSettings reads, has no folder to run in. No I/O: the caller
  # converts the project file with plutil.
  module ProjectNumbers
    module_function

    # The BuildSettings::Versions of the app in `project`, the Hash that
    # `plutil -convert json` makes of a project.pbxproj: the numbers that the
    # Release configuration of the app's target sets, nil for one it does not
    # set. Raises ArgumentError when the project has no such configuration.
    def read(project)
      settings = project.fetch("objects", {}).each_value.filter_map { |object| release_settings(object) }.first
      raise ArgumentError, "no Release configuration of #{Release::BUNDLE_ID} in the project" unless settings

      BuildSettings::Versions.new(
        marketing_version: settings["MARKETING_VERSION"], build: settings["CURRENT_PROJECT_VERSION"]
      )
    end

    # The build settings of `object`, an entry of the project file, when it is
    # the Release configuration of the app's target, else nil.
    def release_settings(object)
      return unless object["isa"] == "XCBuildConfiguration" && object["name"] == "Release"

      settings = object["buildSettings"]
      settings if settings && settings["PRODUCT_BUNDLE_IDENTIFIER"] == Release::BUNDLE_ID
    end
    private_class_method :release_settings
  end
end
