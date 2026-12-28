require "minitest/autorun"
require "fileutils"
require "tmpdir"

# Exercise the actual lanes with temporary projects and fake command results.
# No command is executed; F-Droid files are redirected to the temporary project.
class LaneError < StandardError; end
class GithubFinished < StandardError; end

module UI
  def self.message(_message); end
  def self.important(_message); end
  def self.input(_message)
    "developer@example.com"
  end
  def self.user_error!(message)
    raise LaneError, message
  end
  def self.success(_message)
    raise GithubFinished
  end
end

class InternalLaneTest < Minitest::Test
  NOTES = "- New: English release notes\n- Fix: Photo sharing"

  def setup
    @root = File.realpath(Dir.mktmpdir("twonly-internal-test"))
    FileUtils.mkdir_p(File.join(@root, "fastlane"))
    File.write(File.join(@root, "pubspec.yaml"), "version: 1.2.3+42\n")
    File.write(File.join(@root, "CHANGELOG.md"), "## 1.2.30\n\nWrong version\n\n## [1.2.3]\n\n#{NOTES}\n\n## 1.2.2\n\nOld notes\n")
    @bundle = File.join(@root, "build/app/outputs/bundle/release/app-release.aab")
    FileUtils.mkdir_p(File.dirname(@bundle))
    File.write(@bundle, "stale bundle")
    @lane = LaneHarness.new(@root)
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def test_builds_from_project_root_before_uploading_the_fresh_bundle
    Dir.mktmpdir("twonly-internal-caller") do |caller_dir|
      Dir.chdir(caller_dir) do
        @lane.run_internal
        assert_equal File.realpath(caller_dir), Dir.pwd
      end
    end

    assert_equal [File.realpath(@root)], @lane.bundle_build_directories
    assert_equal [["flutter build appbundle --release"]], @lane.commands
    assert_equal 1, @lane.play_uploads.length
    assert_equal "fresh bundle", @lane.play_uploads.first.fetch(:bundle)
    assert_equal @bundle, @lane.play_uploads.first.fetch(:aab)
    assert_equal "internal", @lane.play_uploads.first.fetch(:track)
    assert_equal({ "en-US/changelogs/default.txt" => NOTES }, @lane.play_uploads.first.fetch(:changelogs))
    refute @lane.play_uploads.first.fetch(:skip_upload_changelogs)
    refute File.exist?(@lane.play_uploads.first.fetch(:metadata_path))
  end

  def test_missing_or_unmatched_changelog_uses_the_same_fallback_as_fdroid
    [nil, "## 1.2.30\n\nWrong version\n", "## 1.2.3\n\n"].each do |content|
      changelog = File.join(@root, "CHANGELOG.md")
      content ? File.write(changelog, content) : FileUtils.rm_f(changelog)
      @lane.run_internal
      assert_equal({ "en-US/changelogs/default.txt" => "Small bug fixes." }, @lane.play_uploads.last.fetch(:changelogs))
    end
  end

  def test_failed_upload_cleans_up_temporary_metadata
    @lane.fail_play_upload = true
    assert_raises(LaneError) { @lane.run_internal }
    refute File.exist?(@lane.play_uploads.last.fetch(:metadata_path))
  end

  def test_failed_build_never_uploads_an_existing_stale_bundle
    @lane.fail_build = true
    error = assert_raises(LaneError) { @lane.run_internal }
    assert_match(/Build failed/, error.message)
    assert_empty @lane.play_uploads
    assert_equal "stale bundle", File.read(@bundle)
  end
end

class TestflightLaneTest < Minitest::Test
  def setup
    @auth_environment = %w[PILOT_API_KEY_PATH APP_STORE_CONNECT_API_KEY_PATH PILOT_API_KEY APP_STORE_CONNECT_API_KEY PILOT_USERNAME FASTLANE_USER].to_h { |name| [name, ENV[name]] }
    @auth_environment.each_key { |name| ENV.delete(name) }
    @root = File.realpath(Dir.mktmpdir("twonly-testflight-test"))
    FileUtils.mkdir_p(File.join(@root, "fastlane"))
    @ipa_dir = File.join(@root, "build/ios/ipa")
    FileUtils.mkdir_p(@ipa_dir)
    File.write(File.join(@ipa_dir, "old.ipa"), "stale IPA")
    @lane = LaneHarness.new(@root)
  end

  def teardown
    FileUtils.remove_entry(@root)
    @auth_environment.each { |name, value| ENV[name] = value }
  end

  def test_builds_from_project_root_and_uploads_only_the_new_ipa
    Dir.mktmpdir("twonly-testflight-caller") do |caller_dir|
      Dir.chdir(caller_dir) do
        @lane.run_beta
        assert_equal File.realpath(caller_dir), Dir.pwd
      end
    end
    assert_equal [File.realpath(@root)], @lane.ipa_build_directories
    assert_equal 1, @lane.commands.length
    assert_equal ["flutter", "build", "ipa", "--release", "--export-options-plist"], @lane.commands.first.first(5)
    assert_match(/<key>signingStyle<\/key><string>automatic<\/string>/, @lane.ipa_export_options)
    assert_match(/<key>teamID<\/key><string>CN332ZUGRP<\/string>/, @lane.ipa_export_options)
    refute_match(/<key>(signingCertificate|provisioningProfiles)<\/key>/, @lane.ipa_export_options)
    refute File.exist?(@lane.commands.first.last)
    assert_equal 1, @lane.testflight_uploads.length
    upload = @lane.testflight_uploads.first
    assert_equal File.join(@ipa_dir, "twonly.ipa"), upload.fetch(:ipa)
    assert_equal "fresh IPA", upload.fetch(:binary)
    assert_equal "eu.twonly", upload.fetch(:app_identifier)
    assert_equal "6743774441", upload.fetch(:apple_id)
    assert_equal "developer@example.com", upload.fetch(:username)
    assert upload.fetch(:skip_waiting_for_build_processing)
    refute File.exist?(File.join(@ipa_dir, "old.ipa"))
  end

  def test_failed_build_does_not_upload
    @lane.fail_build = true
    assert_raises(LaneError) { @lane.run_beta }
    assert_empty @lane.testflight_uploads
  end

  def test_successful_archive_without_an_export_does_not_upload_a_stale_ipa
    @lane.ipa_exports = []
    error = assert_raises(LaneError) { @lane.run_beta }
    assert_match(/found 0/, error.message)
    assert_empty @lane.testflight_uploads
  end

  def test_ambiguous_exports_do_not_upload
    @lane.ipa_exports = ["one.ipa", "two.ipa"]
    error = assert_raises(LaneError) { @lane.run_beta }
    assert_match(/found 2/, error.message)
    assert_empty @lane.testflight_uploads
  end

  def test_reexports_the_existing_archive_without_a_flutter_build
    archive = File.join(@root, "build/ios/archive/Runner.xcarchive")
    FileUtils.mkdir_p(archive)
    @lane.run_beta(skip_build: "true")
    command = @lane.commands.fetch(0)
    assert_equal 1, @lane.commands.length
    assert_equal ["xcodebuild", "-exportArchive"], command.first(2)
    assert_equal archive, command[command.index("-archivePath") + 1]
    assert_equal @ipa_dir, command[command.index("-exportPath") + 1]
    assert_includes command, "-allowProvisioningUpdates"
    assert_match(/<key>signingStyle<\/key><string>automatic<\/string>/, @lane.ipa_export_options)
    assert_equal 1, @lane.testflight_uploads.length
  end

  def test_missing_archive_stops_before_export_or_upload
    assert_raises(LaneError) { @lane.run_beta(skip_build: true) }
    assert_empty @lane.commands
    assert_empty @lane.testflight_uploads
  end

  def test_failed_reexport_stops_before_upload_and_cleans_up_options
    FileUtils.mkdir_p(File.join(@root, "build/ios/archive/Runner.xcarchive"))
    @lane.fail_build = true
    assert_raises(LaneError) { @lane.run_beta(skip_build: true) }
    assert_empty @lane.testflight_uploads
    command = @lane.commands.fetch(0)
    refute File.exist?(command[command.index("-exportOptionsPlist") + 1])
  end

  def test_passes_the_explicit_username_and_provider_to_the_uploader
    @lane.run_beta(username: "uploader@example.com", provider_public_id: "provider-public-id")
    assert_equal "uploader@example.com", @lane.testflight_uploads.last.fetch(:username)
    assert_equal "provider-public-id", @lane.testflight_uploads.last.fetch(:provider_public_id)
  end

  def test_uses_the_username_from_the_environment
    ENV['PILOT_USERNAME'] = "environment@example.com"
    @lane.run_beta
    assert_equal "environment@example.com", @lane.testflight_uploads.last.fetch(:username)
  end

  def test_api_key_authentication_does_not_receive_conflicting_username
    ENV['PILOT_API_KEY_PATH'] = "/outside-repository/api-key.json"
    ENV['PILOT_USERNAME'] = "unused@example.com"
    @lane.run_beta
    refute @lane.testflight_uploads.last.key?(:username)
  end
end

class PromoteLaneTest < Minitest::Test
  def setup
    @lane = LaneHarness.new("/unused-project")
  end

  def test_promotes_to_each_destination_without_building_or_reading_a_bundle
    { "closed" => "twonly-closed-tests", "open" => "beta", "production" => "production",
      "my-closed-track" => "my-closed-track" }.each do |input, destination|
      @lane.run_promote(track: input)
      upload = @lane.play_uploads.last
      assert_equal "internal", upload.fetch(:track)
      assert_equal destination, upload.fetch(:track_promote_to)
      assert_equal "completed", upload.fetch(:track_promote_release_status)
      assert upload.fetch(:skip_upload_apk)
      assert upload.fetch(:skip_upload_aab)
      assert upload.fetch(:skip_upload_changelogs)
      refute upload.key?(:aab)
      refute upload.key?(:apk)
    end
    assert_equal 4, @lane.play_uploads.length
    assert_empty @lane.commands
  end

  def test_defaults_to_all_destinations_and_always_promotes_from_internal
    [{}, { track: nil }, { track: "" }, { track: "  " }, { track: "all" }].each do |options|
      @lane.play_uploads.clear
      @lane.run_promote(options)

      assert_equal %w[twonly-closed-tests beta production], @lane.play_uploads.map { |upload| upload.fetch(:track_promote_to) }
      @lane.play_uploads.each do |upload|
        assert_equal "internal", upload.fetch(:track)
        assert_equal "completed", upload.fetch(:track_promote_release_status)
        %i[skip_upload_apk skip_upload_aab skip_upload_metadata skip_upload_changelogs skip_upload_images skip_upload_screenshots].each do |flag|
          assert upload.fetch(flag)
        end
      end
    end
    assert_empty @lane.commands
  end

  def test_rejects_internal_as_a_destination_before_contacting_google_play
    assert_raises(LaneError) { @lane.run_promote(track: "internal") }
    assert_empty @lane.play_uploads
  end
end

class StoreLaneTest < Minitest::Test
  PLAY = %w[ar da-DK de-DE en-US es-ES fr-FR hi-IN pl-PL pt-BR]
  APP_STORE = %w[ar-SA da de-DE en-US es-ES fr-FR hi pl pt-BR]
  APP = %w[ar da de en es fr hi pl pt]

  def setup
    @root = File.realpath(Dir.mktmpdir("twonly-store-test"))
    write("pubspec.yaml", "version: 1.2.3+42\n")
    write("CHANGELOG.md", "## 1.2.3\n\n- New: Filters\n")
    FileUtils.mkdir_p(File.join(@root, "fastlane"))
    write("docs/screenshots/take_screenshots.sh", "")
    PLAY.each do |code|
      write("metadata/#{code}/title.txt", "twonly\n")
      write("metadata/#{code}/short_description.txt", "Short #{code}")
      write("metadata/#{code}/full_description.txt", "Full #{code}")
      write("metadata/#{code}/images/featureGraphic.png", "banner #{code}")
      write("metadata/#{code}/images/phoneScreenshots/02_face_filter.png", "0 #{code}")
      write("metadata/#{code}/images/phoneScreenshots/01_chat_list.png", "1 #{code}")
    end
    APP_STORE.each { |code| write("fastlane/app_store/#{code}/legal.txt", "Legal #{code}") }
    APP.each do |code|
      write("docs/screenshots/output/app-store/#{code}/02_face_filter.png", "iphone #{code}")
      write("docs/screenshots/output/app-store/#{code}/header.png", "header")
      write("docs/screenshots/output/app-store/#{code}/search.png", "search")
      write("docs/screenshots/output/app-store/#{code}/ipad-13/02_face_filter.png", "ipad #{code}")
    end
    @lane = LaneHarness.new(@root)
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def write(path, text)
    path = File.join(@root, path)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  def test_screenshots_are_taken_and_go_to_both_stores_without_texts
    @lane.run_store(:store_screenshots)

    assert_equal [[File.join(@root, "docs/screenshots/take_screenshots.sh"), "-m", "-n"]], @lane.commands
    play = @lane.play_uploads.fetch(0)
    assert play.fetch(:skip_upload_metadata)
    refute play.fetch(:skip_upload_screenshots)
    assert play.fetch(:skip_upload_aab)
    assert_empty play.fetch(:changelogs)
    store = @lane.app_store_uploads.fetch(0)
    assert store.fetch(:skip_metadata)
    refute store.fetch(:submit_for_review)
    assert_equal "1.2.3", store.fetch(:app_version)
    assert_equal (APP_STORE + ["en-GB"]).flat_map { |code| ["#{code}/ipad_02_face_filter.png", "#{code}/iphone_02_face_filter.png"] }.sort, store.fetch(:files).keys.sort
    assert_equal "ipad en", store.fetch(:files).fetch("en-GB/ipad_02_face_filter.png")
    assert_equal "ipad hi", store.fetch(:files).fetch("hi/ipad_02_face_filter.png")
  end

  def test_texts_go_to_both_stores_without_taking_screenshots
    @lane.run_store(:store_texts)

    assert_empty @lane.commands
    assert_equal PLAY, @lane.play_uploads.fetch(0).fetch(:changelogs).keys.map { |file| file.split("/").first }.uniq.sort
    store = @lane.app_store_uploads.fetch(0)
    assert store.fetch(:skip_screenshots)
    refute store.key?(:creative_assets)
    assert_equal "Full da-DK\n\nLegal da", store.fetch(:files).fetch("da/description.txt")
    assert_equal "- New: Filters", store.fetch(:files).fetch("da/release_notes.txt")
    refute store.fetch(:files).key?("de-DE/release_notes.txt")
    assert_equal "Full en-US\n\nLegal en-US", store.fetch(:files).fetch("en-GB/description.txt")
  end

  def test_nothing_is_uploaded_when_a_language_is_incomplete
    FileUtils.rm(File.join(@root, "docs/screenshots/output/app-store/pl/ipad-13/02_face_filter.png"))
    error = assert_raises(LaneError) { @lane.run_store(:store_screenshots, skip_capture: true) }
    assert_match(/pl has 0 for ipad/, error.message)
    write("metadata/fr-FR/short_description.txt", "x" * 81)
    assert_raises(LaneError) { @lane.run_store(:store_texts) }
    assert_empty @lane.play_uploads
    assert_empty @lane.app_store_uploads
  end

  def test_header_and_search_pictures_go_to_every_app_store_language
    @lane.run_store(:store_headers)
    @lane.run_store(:store_screenshots, skip_capture: true, store: "app_store")

    headers, screenshots = @lane.app_store_uploads
    assert headers.fetch(:skip_metadata)
    assert headers.fetch(:skip_screenshots)
    refute headers.fetch(:submit_for_review)
    assert_empty headers.fetch(:files)
    assert_equal headers.fetch(:creative_assets), screenshots.fetch(:creative_assets)
    assets = headers.fetch(:creative_assets)
    assert_equal (APP_STORE + ["en-GB"]).sort, assets.map { |asset| asset.fetch(:locale) }.uniq.sort
    assert_equal 20, assets.uniq { |asset| asset.values_at(:locale, :placement_type) }.length
    search = assets.find { |asset| asset[:locale] == "en-GB" && asset[:placement_type] == "APP_STORE_SEARCH_RESULTS_ASSET" }
    assert search.fetch(:path).end_with?("app-store/en/search.png")

    FileUtils.rm(File.join(@root, "docs/screenshots/output/app-store/hi/search.png"))
    assert_raises(LaneError) { @lane.run_store(:store_screenshots, skip_capture: true) }
    assert_empty @lane.play_uploads
    assert_equal 2, @lane.app_store_uploads.length
  end

  def test_a_test_run_only_goes_to_google_play
    @lane.run_store(:store_entries, skip_capture: true, validate_only: true)

    assert @lane.play_uploads.fetch(0).fetch(:validate_only)
    assert_empty @lane.app_store_uploads
    assert_raises(LaneError) { @lane.run_store(:store_texts, store: "app_store", validate_only: true) }
    assert_raises(LaneError) { @lane.run_store(:store_texts, store: "amazon") }
  end
end

class AppStorePromoteTest < Minitest::Test
  Build = Struct.new(:id, :app_version, :version, :processing_state, :expired)
  Review = Struct.new(:state)
  Language = Struct.new(:locale, :notes) do
    def update(attributes:)
      self.notes = attributes.fetch(:whats_new)
    end
  end
  Version = Struct.new(:version_string, :languages, :build_id) do
    def get_app_store_version_localizations
      languages
    end

    def select_build(build_id:)
      self.build_id = build_id
    end
  end
  # Lists a new version only at the second look, like App Store Connect may do.
  class App
    attr_accessor :live, :review, :edit, :builds

    def get_live_app_store_version(platform:)
      live
    end

    def get_in_progress_review_submission(platform:)
      review
    end

    def ensure_version!(version, platform:)
      @created = Version.new(version, %w[de-DE en-US fr-FR].map { |locale| Language.new(locale, "Old") })
    end

    def get_edit_app_store_version(platform:)
      found = edit
      self.edit = @created
      found
    end
  end

  def setup
    @root = File.realpath(Dir.mktmpdir("twonly-app-store-test"))
    FileUtils.mkdir_p(File.join(@root, "fastlane"))
    # The project may already be ahead of the build in TestFlight.
    File.write(File.join(@root, "pubspec.yaml"), "version: 1.2.4+43\n")
    File.write(File.join(@root, "CHANGELOG.md"), "## 1.2.4\n\n- Next\n\n## 1.2.3\n\n- New: Filters\n")
    @app = App.new
    @app.live = Version.new("1.2.2", [])
    @app.builds = [Build.new("bad", "1.2.4", "43", "INVALID", false), Build.new("new", "1.2.3", "42", "VALID", false), Build.new("old", "1.2.2", "41", "VALID", false)]
    @lane = LaneHarness.new(@root)
    app = @app
    @lane.define_singleton_method(:app_store_app) { |_username| app }
    @lane.define_singleton_method(:testflight_builds) { |_app| app.builds }
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def test_prepares_the_latest_build_with_the_english_changelog_in_every_language
    @lane.run_ios_promote

    assert_equal "1.2.3", @app.edit.version_string
    assert_equal "new", @app.edit.build_id
    assert_equal ["- New: Filters"], @app.edit.languages.map(&:notes).uniq
    assert_equal [5], @lane.delays
    assert_empty @lane.commands
  end

  def test_a_rejected_version_can_get_a_new_build
    @app.review = Review.new("UNRESOLVED_ISSUES")
    @lane.run_ios_promote
    assert_equal "new", @app.edit.build_id
  end

  def test_changes_nothing_when_the_build_cannot_be_promoted
    cases = {
      /still processing/ => -> { @app.builds[1].processing_state = "PROCESSING" },
      /no usable build/ => -> { @app.builds = [] },
      /already in the App Store/ => -> { @app.live = Version.new("1.2.3", []) },
      /in review/ => -> { @app.review = Review.new("WAITING_FOR_REVIEW") }
    }
    cases.each do |message, prepare|
      setup
      prepare.call
      assert_match message, assert_raises(LaneError) { @lane.run_ios_promote }.message
      assert_nil @app.instance_variable_get(:@created)
      FileUtils.remove_entry(@root)
    end
    setup
  end
end

class LaneHarness
  EXPECTED_CERTIFICATE = "e3c44d568c67f932ac8c3390998ab95ee8ff2d7a073c24e3667793e6eacd770a"

  Status = Struct.new(:ok) do
    def success?
      ok
    end
  end

  attr_accessor :view_result, :upload_failures, :fail_build, :fail_play_upload
  attr_accessor :ipa_exports
  attr_reader :commands, :delays, :notes, :signature_results
  attr_reader :play_uploads, :bundle_build_directories
  attr_reader :testflight_uploads, :ipa_build_directories
  attr_reader :ipa_export_options
  attr_reader :fdroid_update_directories

  def initialize(root)
    @root = root
    @commands = []
    @delays = []
    @lanes = {}
    @view_result = [true, "Existing release"]
    @upload_failures = 0
    @signature_results = {}
    @play_uploads = []
    @bundle_build_directories = []
    @testflight_uploads = []
    @ipa_build_directories = []
    @ipa_exports = ["twonly.ipa"]
    @fdroid_update_directories = []
    source = File.read(File.expand_path("../Fastfile", __dir__))
    source = source.gsub("/Users/tobi/Documents/drive/twonly/F-Droid", File.join(root, "deployment/F-Droid"))
    # Fastlane evaluates Fastfile with a relative filename. In that case,
    # __dir__ follows the working directory when a lane changes directories.
    instance_eval(source, "Fastfile")
  end

  def default_platform(_platform); end
  def platform(platform, &block)
    @platform = platform
    instance_eval(&block)
  end
  def desc(_description); end
  def lane(name, &block)
    @lanes[name] = block
    # Both platforms have a promote lane.
    @lanes[:"#{@platform}_#{name}"] = block
  end
  def run(options = {})
    Dir.chdir(File.join(@root, "fastlane")) { @lanes.fetch(:fdroid).call(options) }
  end
  def run_internal
    Dir.chdir(File.join(@root, "fastlane")) { @lanes.fetch(:internal).call }
  end
  def run_promote(options = {})
    @lanes.fetch(:android_promote).call(options)
  end
  def run_ios_promote(options = {})
    Dir.chdir(File.join(@root, "fastlane")) { @lanes.fetch(:ios_promote).call(options) }
  end
  def run_beta(options = {})
    Dir.chdir(File.join(@root, "fastlane")) { @lanes.fetch(:beta).call(options) }
  end
  def upload_to_testflight(**options)
    @testflight_uploads << options.merge(binary: File.read(options.fetch(:ipa)))
  end
  def upload_to_play_store(**options)
    if options[:metadata_path]
      metadata_path = options[:metadata_path]
      changelogs = Dir.glob(File.join(metadata_path, "**", "*.txt")).to_h do |file|
        [file.delete_prefix("#{metadata_path}/"), File.read(file)]
      end
      options = options.merge(changelogs: changelogs)
    end
    @play_uploads << (options[:aab] ? options.merge(bundle: File.read(options[:aab])) : options)
    raise LaneError, "Play upload failed" if fail_play_upload
  end
  def run_store(name, options = {})
    Dir.chdir(File.join(@root, "fastlane")) { @lanes.fetch(name).call(options) }
  end
  def upload_to_app_store(**options)
    files = [options[:metadata_path], options[:screenshots_path]].flat_map do |folder|
      Dir.glob(File.join(folder, "**", "*")).select { |file| File.file?(file) }.map { |file| [file.delete_prefix("#{folder}/"), File.read(file)] }
    end
    (@app_store_uploads ||= []) << options.merge(files: files.to_h)
  end
  def app_store_uploads
    @app_store_uploads || []
  end
  def sleep(seconds)
    @delays << seconds
  end

  def sh(*command, **_options, &block)
    @commands << command
    if command.first.start_with?("rm -f ")
      return ""
    end
    if command.first.start_with?("chmod +x ./update.sh && TWONLY_APP_DIR=")
      @fdroid_update_directories << Dir.pwd
      return "Updated"
    end
    if command.first(3) == ["flutter", "build", "ipa"] || command.first(2) == ["xcodebuild", "-exportArchive"]
      @ipa_build_directories << Dir.pwd
      options_flag = command.first == "flutter" ? "--export-options-plist" : "-exportOptionsPlist"
      @ipa_export_options = File.read(command[command.index(options_flag) + 1])
      raise LaneError, "Build failed" if fail_build
      ipa_dir = File.join(Dir.pwd, "build/ios/ipa")
      FileUtils.mkdir_p(ipa_dir)
      ipa_exports.each { |name| File.write(File.join(ipa_dir, name), "fresh IPA") }
      return "Built"
    end
    return "Taken" if command.first.end_with?("/take_screenshots.sh")
    if command == ["flutter build appbundle --release"]
      @bundle_build_directories << Dir.pwd
      raise LaneError, "Build failed" if fail_build
      path = File.join(Dir.pwd, "build/app/outputs/bundle/release/app-release.aab")
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "fresh bundle")
      return "Built"
    end
    if command == ["flutter build apk --release --split-per-abi"]
      raise LaneError, "Build failed" if fail_build
      return "Built"
    end
    if File.basename(command.first) == "apksigner"
      result = signature_results.fetch(File.basename(command.last), [true, "Signer #1 certificate SHA-256 digest: #{EXPECTED_CERTIFICATE}\n"])
      return block.call(Status.new(result[0]), result[1], command.join(" "))
    end
    case command.first(3)
    when ["gh", "release", "view"]
      block.call(Status.new(view_result[0]), view_result[1], command.join(" "))
    when ["gh", "release", "create"]
      @notes = File.read(command[command.index("--notes-file") + 1])
      "Created"
    when ["gh", "release", "upload"]
      if upload_failures > 0
        @upload_failures -= 1
        raise LaneError, "Upload interrupted"
      end
      "Uploaded"
    else
      raise "Unexpected command: #{command.inspect}"
    end
  end
end

class FdroidLaneTest < Minitest::Test
  NOTES = "- Fix: multiline release notes\n- Literal `$(text)` and 'quotes'"

  def setup
    @temp_root = File.realpath(Dir.mktmpdir("twonly-fdroid-test"))
    @root = File.join(@temp_root, "app with spaces")
    FileUtils.mkdir_p(File.join(@root, "fastlane"))
    FileUtils.mkdir_p(File.join(@root, "android"))
    File.write(File.join(@root, "android/key.github.properties"), "github fixture")
    @apksigner = File.join(@root, "sdk/build-tools/36.0.0/apksigner")
    FileUtils.mkdir_p(File.dirname(@apksigner))
    File.write(@apksigner, "fixture apksigner")
    FileUtils.chmod(0755, @apksigner)
    File.write(File.join(@root, "android/local.properties"), "sdk.dir=#{File.join(@root, 'sdk')}\n")
    File.write(File.join(@root, "pubspec.yaml"), "version: 1.2.3+42\n")
    File.write(File.join(@root, "CHANGELOG.md"), "## 1.2.3\n\n#{NOTES}\n\n## 1.2.2\n\nOld notes\n")
    @apk_dir = File.join(@root, "build/app/outputs/flutter-apk")
    FileUtils.mkdir_p(@apk_dir)
    ["app-arm64-v8a-release.apk", "app-armeabi-v7a-release.apk"].each do |name|
      File.write(File.join(@apk_dir, name), "fixture APK")
    end
    @lane = LaneHarness.new(@root)
  end

  def teardown
    FileUtils.remove_entry(@temp_root)
  end

  def commands(action)
    @lane.commands.select { |command| command.first(3) == ["gh", "release", action] }
  end

  def test_resume_existing_release_without_rebuilding
    assert_raises(GithubFinished) { @lane.run(skip_build: "true") }
    assert_empty commands("create")
    assert_equal 2, commands("upload").length
    assert commands("upload").all? { |command| command.last == "--clobber" }
    assert_equal [@apksigner, @apksigner, "gh", "gh", "gh"], @lane.commands.map(&:first)
    assert_equal Dir.glob(File.join(@apk_dir, "*.apk")), @lane.commands.first(2).map(&:last)
    assert @lane.commands.first(2).all? { |command| command[1..2] == ["verify", "--print-certs"] }
  end

  def test_fdroid_update_receives_the_project_root_after_changing_directories
    original_success = UI.method(:success)
    UI.define_singleton_method(:success) { |_message| }
    fdroid_dir = File.join(@root, "deployment/F-Droid")
    FileUtils.mkdir_p(fdroid_dir)
    File.write(File.join(fdroid_dir, "update.sh"), "fixture update script")

    @lane.run(skip_build: true)

    assert_equal [File.realpath(fdroid_dir)], @lane.fdroid_update_directories
    assert_equal ["chmod +x ./update.sh && TWONLY_APP_DIR=#{Shellwords.escape(@root)} ./update.sh"], @lane.commands.last
    assert_equal %w[eu.twonly_v1.2.3-app-arm64-v8a-release.apk eu.twonly_v1.2.3-app-armeabi-v7a-release.apk],
                 Dir.children(File.join(fdroid_dir, "repo")).sort
  ensure
    UI.define_singleton_method(:success, original_success)
  end

  def test_missing_release_is_created_with_exact_notes_before_uploads
    @lane.view_result = [false, "release not found"]
    assert_raises(GithubFinished) { @lane.run(skip_build: true) }
    assert_equal 1, commands("create").length
    assert_equal NOTES, @lane.notes
    assert_equal "v1.2.3", commands("create").first[3]
    assert_equal ["view", "create", "upload", "upload"], @lane.commands.select { |command| command.first == "gh" }.map { |command| command[2] }
  end

  def test_transient_upload_errors_are_retried_per_asset
    @lane.upload_failures = 2
    assert_raises(GithubFinished) { @lane.run(skip_build: true) }
    uploads = commands("upload")
    assert_equal 4, uploads.length
    assert_equal 1, uploads.first(3).map { |command| command[4] }.uniq.length
    refute_equal uploads[2][4], uploads[3][4]
    assert_equal [5, 10], @lane.delays
  end

  def test_permanent_upload_failure_stops_before_fdroid
    @lane.upload_failures = 10
    error = assert_raises(LaneError) { @lane.run(skip_build: true) }
    assert_match(/Upload interrupted/, error.message)
    assert_equal 3, commands("upload").length
  end

  def test_authentication_and_network_errors_do_not_create_a_release
    @lane.view_result = [false, "HTTP 401: Bad credentials"]
    error = assert_raises(LaneError) { @lane.run(skip_build: true) }
    assert_match(/Could not check GitHub release/, error.message)
    assert_empty commands("create")
    assert_empty commands("upload")
  end

  def test_missing_apks_stop_before_github
    FileUtils.rm_f(Dir.glob(File.join(@apk_dir, "*.apk")))
    error = assert_raises(LaneError) { @lane.run(skip_build: true) }
    assert_match(/No release APKs found/, error.message)
    assert_empty @lane.commands
  end

  def test_wrong_certificate_on_any_apk_stops_all_publishing
    @lane.signature_results["app-armeabi-v7a-release.apk"] = [true, "Signer #1 certificate SHA-256 digest: 2cf34fd57fe6c938f94fa2e9249219bcef3af3f719190b0c0527adef5b7dc14b\n"]

    [{}, {skip_build: true}].each do |options|
      error = assert_raises(LaneError) { @lane.run(options) }
      assert_match(/Unexpected signing certificate for app-armeabi-v7a-release.apk/, error.message)
      assert_empty @lane.commands.select { |command| command.first == "gh" }
    end
  end

  def test_invalid_apk_signature_stops_publishing_even_if_certificate_matches
    @lane.signature_results["app-arm64-v8a-release.apk"] = [false, "Signer #1 certificate SHA-256 digest: #{LaneHarness::EXPECTED_CERTIFICATE}\nDOES NOT VERIFY"]
    error = assert_raises(LaneError) { @lane.run(skip_build: true) }
    assert_match(/APK signature verification failed/, error.message)
    assert_empty commands("view")
    assert_empty commands("upload")
  end

  def test_missing_certificate_digest_stops_publishing
    @lane.signature_results["app-arm64-v8a-release.apk"] = [true, "No certificate digest\n"]
    error = assert_raises(LaneError) { @lane.run(skip_build: true) }
    assert_match(/Unexpected signing certificate/, error.message)
    assert_empty commands("view")
  end

  def test_additional_signer_stops_publishing
    @lane.signature_results["app-arm64-v8a-release.apk"] = [true, "Signer #1 certificate SHA-256 digest: #{LaneHarness::EXPECTED_CERTIFICATE}\nSigner #2 certificate SHA-256 digest: #{'0' * 64}\n"]
    error = assert_raises(LaneError) { @lane.run(skip_build: true) }
    assert_match(/Unexpected signing certificate/, error.message)
    assert_empty commands("view")
  end

  def test_missing_apksigner_stops_publishing
    FileUtils.rm(@apksigner)
    previous_environment = %w[ANDROID_HOME ANDROID_SDK_ROOT PATH].to_h { |key| [key, ENV[key]] }
    previous_environment.each_key { |key| ENV[key] = "" }

    error = assert_raises(LaneError) { @lane.run(skip_build: true) }
    assert_match(/Could not find apksigner/, error.message)
    assert_empty @lane.commands
  ensure
    previous_environment&.each { |key, value| ENV[key] = value }
  end

  def test_normal_run_builds_and_restores_signing_configuration
    key = File.join(@root, "android/key.properties")
    File.write(key, "original fixture")
    File.write(File.join(@root, "android/key.github.properties"), "github fixture")
    assert_raises(GithubFinished) { @lane.run }
    assert_equal ["flutter build apk --release --split-per-abi"], @lane.commands.first
    assert_equal "original fixture", File.read(key)
    refute File.exist?(key + ".backup")
  end

  def test_missing_github_signing_configuration_stops_building_and_publishing
    FileUtils.rm(File.join(@root, "android/key.github.properties"))
    key = File.join(@root, "android/key.properties")
    File.write(key, "original fixture")

    [{}, {skip_build: true}].each do |options|
      error = assert_raises(LaneError) { @lane.run(options) }
      assert_match(/Missing android\/key.github.properties/, error.message)
      assert_empty @lane.commands
      assert_equal "original fixture", File.read(key)
      refute File.exist?(key + ".backup")
    end
  end

  def test_build_failure_restores_signing_configuration_and_stops_publishing
    key = File.join(@root, "android/key.properties")
    File.write(key, "original fixture")
    File.write(File.join(@root, "android/key.github.properties"), "github fixture")
    @lane.fail_build = true
    assert_raises(LaneError) { @lane.run }
    assert_equal "original fixture", File.read(key)
    assert_empty commands("view")
    assert_empty commands("upload")
  end
end
