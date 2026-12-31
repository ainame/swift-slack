# frozen_string_literal: true

require 'yaml'
require_relative 'java_openapi/fixture_placeholders'

# Hand-written OpenAPI documents for Slack APIs that are not Web API methods (scripts/rest_apis/*.yml): they have
# their own servers, HTTP methods and paths, and slack-api-ref does not define them. scripts/generate_webapi.rb
# merges them into the Web API document, so they share its generator run, java-slack-sdk models and fixture checks.
# scripts/process_webapi.rb then gives each API its own protocol, which the API's hand-written client
# (Sources/SlackClient/Client) conforms to, so its operations do not appear on `Slack.client`.
#
# Response schemas still come from java-slack-sdk where it has a class. Extensions:
#   x-java-class: <FQN>    in a component schema, replaced by the schema generated from that Java class. A schema
#                          with nothing else becomes the name of the class wherever other classes refer to it.
#   x-swift-accessors      as in scripts/handwritten_schemas.yml
#   x-swift-trait          the package trait that the API's code is compiled for; Package.swift must declare it
#   x-swift-client         the hand-written client type that gets the API's operations
#   x-operation-prefix     what the operation IDs start with, so they cannot clash with Web API methods. The Swift
#                          methods leave it out: `scimUsersList` becomes `SCIMClient.usersList`.
#   x-schema-prefix        what the names of the component schemas start with, so they cannot clash
#   x-swift-names          Swift names for OpenAPI names that would translate to unreadable identifiers
#   x-java-fixtures        operation ID => java-slack-sdk fixture under json-logs/samples, for `make check-fixtures`,
#                          which checks it against the schema of the operation's 200 response
#   x-java-fixture-ignored-keys  top-level keys of those fixtures that the successful response does not have
class RESTAPIDocument
  DIRECTORY = File.expand_path('../rest_apis', __dir__)

  def self.load_all(directory = DIRECTORY)
    Dir.glob(File.join(directory, '*.yml')).sort.map { |path| new(YAML.safe_load_file(path), path) }
  end

  attr_reader :paths, :schemas

  def initialize(document, source)
    @document = document
    @source = File.basename(source)
    @paths = inline_references(document.fetch('paths'))
    @schemas = document.dig('components', 'schemas') || {}
    validate!
  end

  def swift_names
    @document.fetch('x-swift-names', {})
  end

  # [schema name, payload] of each java-slack-sdk fixture of an `x-rest-apis` entry.
  def self.fixtures(summary, samples_dir)
    summary.fetch('fixtures').map do |name, fixture|
      json = FixturePlaceholders.parse(File.read(File.join(samples_dir, "#{fixture}.json")))
      [name, json.is_a?(Hash) ? json.except(*summary.fetch('ignored_fixture_keys')) : json]
    end
  end

  # The paths of the merged document that are Web API methods: named after the method, and always `POST`.
  def self.web_api_paths(openapi)
    rest_operations = openapi.fetch('x-rest-apis', []).flat_map { |api| api.fetch('operations') }
    openapi.fetch('paths').reject do |_, item|
      item.any? { |_, operation| operation.is_a?(Hash) && rest_operations.include?(operation['operationId']) }
    end
  end

  # The entry of this API in the merged document's `x-rest-apis`.
  def summary
    {
      'trait' => @document.fetch('x-swift-trait'),
      'server' => @document.fetch('servers').first.fetch('url'),
      'client' => @document.fetch('x-swift-client'),
      'operation_prefix' => @document.fetch('x-operation-prefix'),
      'operations' => operation_ids,
      'schemas' => schemas.keys,
      'fixtures' => fixtures_by_schema,
      'ignored_fixture_keys' => @document.fetch('x-java-fixture-ignored-keys', []),
    }
  end

  # Merges the paths into `openapi`; the schema builder emits the schemas.
  def merge_into(openapi)
    clashes = openapi['paths'].keys & paths.keys
    raise "#{@source}: path already defined: #{clashes.join(', ')}" unless clashes.empty?

    openapi['paths'].merge!(paths)
    (openapi['x-rest-apis'] ||= []) << summary
  end

  private

  def operations
    paths.values.flat_map { |item| item.except('parameters').values }
  end

  def operation_ids
    operations.map { |operation| operation.fetch('operationId') }
  end

  def fixtures_by_schema
    pairs = @document.fetch('x-java-fixtures', {}).map do |id, fixture|
      operation = operations.find { |candidate| candidate['operationId'] == id } or
        raise "#{@source}: x-java-fixtures names unknown operation #{id}"
      [operation.dig('responses', '200', 'content', 'application/json', 'schema', '$ref').split('/').last, fixture]
    end
    duplicates = pairs.map(&:first).tally.select { |_, count| count > 1 }.keys
    raise "#{@source}: several x-java-fixtures operations return #{duplicates.join(', ')}" unless duplicates.empty?

    pairs.to_h
  end

  # `fragment` with references to the document's own parameters and responses replaced by what they refer to, so
  # that schemas are the only components of the merged document.
  def inline_references(fragment)
    case fragment
    when Array then fragment.map { |element| inline_references(element) }
    when Hash
      kind, name = fragment['$ref']&.match(%r{\A#/components/(parameters|responses)/(.+)\z})&.captures
      return inline_references(@document.fetch('components').fetch(kind).fetch(name)) if kind

      fragment.transform_values { |value| inline_references(value) }
    else fragment
    end
  end

  def validate!
    raise "#{@source}: exactly one server is supported" unless @document.fetch('servers').size == 1

    prefix = @document.fetch('x-operation-prefix')
    unprefixed = operation_ids.reject { |id| id.match?(/\A#{prefix}[A-Z]/) }
    raise "#{@source}: operation IDs must start with #{prefix}: #{unprefixed.join(', ')}" unless unprefixed.empty?

    prefix = @document.fetch('x-schema-prefix')
    unprefixed = schemas.keys.reject { |name| name.start_with?(prefix) }
    raise "#{@source}: schema names must start with #{prefix}: #{unprefixed.join(', ')}" unless unprefixed.empty?
  end
end
