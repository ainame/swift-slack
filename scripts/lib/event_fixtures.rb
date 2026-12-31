# frozen_string_literal: true

require 'json'
require 'yaml'

# The event fixtures that select and check generated events: upstream java-slack-sdk's recorded
# json-logs/samples/events/<Name>Payload.json, plus the downstream payloads in scripts/event_fixtures/ for
# events that java-slack-sdk models but has not recorded (scripts/event_fixtures.yml).
#
# A downstream payload is a verbatim copy of the JSON that an upstream unit test deserializes into the event
# class, and generation fails unless it still equals that JSON. It also fails when an entry and its payload file do
# not pair up, and when upstream records the event itself, so that the downstream copy is deleted.
#
# A few payloads come from Slack's event reference instead (`docs`), because no upstream test has one. Nothing
# here can compare those with the page, so only the page's address and the payload's `type` are checked.
module EventFixtures
  ROOT_DIR = File.expand_path('../..', __dir__)
  SDK_DIR = File.join(ROOT_DIR, 'vendor/java-slack-sdk')
  MANIFEST_PATH = File.join(ROOT_DIR, 'scripts/event_fixtures.yml')
  LOCAL_DIR = File.join(ROOT_DIR, 'scripts/event_fixtures')

  # Slack's reference page of an event, by the event's `type`.
  DOCS_URL = 'https://docs.slack.dev/reference/events/'

  # A Java string literal, with escapes.
  JAVA_STRING = /"((?:\\.|[^"\\])*)"/
  # What may separate the literals of a concatenation: `+`, whitespace and end-of-line comments.
  JAVA_CONCATENATION = %r{(?:[\s+]|//[^\n]*\n)*}
  # The payload an upstream test deserializes: `String json = "..." + "...";`, a `JSON` field, or the event that
  # a Bolt app test wraps in an Events API envelope and dispatches, `buildPayload("..." + "...")`.
  JAVA_JSON_PAYLOAD = /(?:\bString\s+(?:json|JSON)\s*=|\bbuildPayload\()\s*((?:#{JAVA_STRING.source}#{JAVA_CONCATENATION.source})+)[;)]/

  module_function

  # Every event fixture path, sorted by file name. Validates the downstream payloads first.
  def paths(sdk_dir: SDK_DIR, manifest_path: MANIFEST_PATH, local_dir: LOCAL_DIR)
    upstream = Dir.glob(File.join(sdk_dir, 'json-logs/samples/events/*.json'))
    local = local_paths(sdk_dir: sdk_dir, manifest_path: manifest_path, local_dir: local_dir)
    upstream_names = upstream.to_h { [File.basename(_1).downcase, _1] }
    local.each do |path|
      recorded = upstream_names[File.basename(path).downcase] or next
      raise "#{relative(recorded, sdk_dir)} now records #{File.basename(path)}: " \
            "delete #{relative(path)} and its event_fixtures.yml entry"
    end
    (upstream + local).sort_by { File.basename(_1) }
  end

  # The downstream payload paths, each checked against its manifest entry and upstream unit test.
  def local_paths(sdk_dir: SDK_DIR, manifest_path: MANIFEST_PATH, local_dir: LOCAL_DIR)
    entries = YAML.safe_load_file(manifest_path) || {}
    files = Dir.glob(File.join(local_dir, '*.json')).to_h { [File.basename(_1, '.json').delete_suffix('Payload'), _1] }

    unlisted = files.keys - entries.keys
    raise "#{relative(local_dir)} has payloads without an event_fixtures.yml entry: #{unlisted.sort.join(', ')}" unless unlisted.empty?

    entries.sort.map do |name, attributes|
      path = files[name] or raise "event_fixtures.yml lists #{name}, but #{relative(local_dir)}/#{name}Payload.json is missing"
      verify_source(name, path, attributes || {}, sdk_dir)
      path
    end
  end

  def verify_source(name, path, attributes, sdk_dir)
    java_test, docs = attributes.values_at('java_test', 'docs')
    raise "event_fixtures.yml: #{name} needs either java_test or docs" unless [java_test, docs].one?
    return verify_copy(path, File.join(sdk_dir, java_test)) if java_test

    expected = "#{DOCS_URL}#{JSON.parse(File.read(path))['type']}"
    raise "event_fixtures.yml: #{name} has docs #{docs}, but its payload belongs to #{expected}" unless docs == expected
  end

  def verify_copy(path, java_test_path)
    raise "#{relative(path)}: upstream unit test #{java_test_path} does not exist" unless File.exist?(java_test_path)

    payloads = java_json_payloads(File.read(java_test_path))
    return if payloads.include?(JSON.parse(File.read(path)))

    raise "#{relative(path)} differs from every payload in #{relative(java_test_path)}; " \
          'copy the payload again'
  end

  # The parsed JSON of each payload in a Java test source (JAVA_JSON_PAYLOAD).
  def java_json_payloads(source)
    source.scan(JAVA_JSON_PAYLOAD).filter_map do |(expression)|
      # The first alternative consumes comments, so that quotes inside them are not read as literals.
      literals = expression.scan(%r{//[^\n]*|#{JAVA_STRING.source}}).flatten.compact
      parse_java_json(literals.map { |literal| JSON.parse("\"#{literal}\"") }.join)
    rescue JSON::ParserError
      nil # a Java escape that JSON lacks, such as \'
    end
  end

  # Gson also reads unquoted keys and single-quoted strings, and some upstream tests use them. YAML's flow
  # syntax covers both, so it reads the text that is not strict JSON. Unlike Gson, YAML needs a space after a
  # colon and converts unquoted values such as `yes` or `012`; a payload with those does not match its copy.
  def parse_java_json(text)
    JSON.parse(text)
  rescue JSON::ParserError
    begin
      YAML.safe_load(text)
    rescue Psych::Exception
      nil
    end
  end

  def relative(path, base = ROOT_DIR)
    path.delete_prefix("#{base}/")
  end
end
