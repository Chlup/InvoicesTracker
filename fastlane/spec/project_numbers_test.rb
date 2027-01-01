# frozen_string_literal: true

require "minitest/autorun"
require "invoices_tracker/project_numbers"

class InvoicesTrackerProjectNumbersTest < Minitest::Test
  Numbers = InvoicesTracker::ProjectNumbers

  TESTS_BUNDLE_ID = "com.michalfousek.TaxesTrackerTests"

  # A build configuration of a target, as `plutil -convert json` gives the entry of the project file.
  def configuration(name, bundle_id, version, build)
    {
      "isa" => "XCBuildConfiguration",
      "name" => name,
      "buildSettings" => {
        "PRODUCT_BUNDLE_IDENTIFIER" => bundle_id, "MARKETING_VERSION" => version, "CURRENT_PROJECT_VERSION" => build
      }
    }
  end

  # A project file as a Hash, with the entries `configurations` among others.
  def project(*configurations)
    objects = { "P" => { "isa" => "PBXProject" }, "C" => { "isa" => "XCConfigurationList", "name" => "Release" } }
    configurations.each_with_index { |entry, index| objects["B#{index}"] = entry }
    { "objects" => objects }
  end

  def test_the_numbers_are_those_of_the_release_configuration_of_the_app
    found = Numbers.read(
      project(
        configuration("Release", TESTS_BUNDLE_ID, "1.0", "1"),
        configuration("Debug", InvoicesTracker::Release::BUNDLE_ID, "1.19.0", "23"),
        configuration("Release", InvoicesTracker::Release::BUNDLE_ID, "1.18.0", "22")
      )
    )

    assert_equal ["1.18.0", "22"], [found.marketing_version, found.build]
  end

  def test_a_project_without_the_release_configuration_of_the_app_is_refused
    other = project(
      configuration("Release", TESTS_BUNDLE_ID, "1.0", "1"),
      configuration("Debug", InvoicesTracker::Release::BUNDLE_ID, "1.18.0", "22")
    )

    [other, project, {}].each do |hash|
      assert_raises(ArgumentError, hash.inspect) { Numbers.read(hash) }
    end
  end
end
