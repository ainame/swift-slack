#!/usr/bin/env ruby
# frozen_string_literal: true

# Splits the Swift code that Apple's swift-openapi-generator emits for .tmp/WebAPI/openapi.json into the
# downstream swift-slack source tree:
#
#   Sources/SlackClient/WebAPI/Generated/
#     APIProtocol.swift, Servers.swift
#     Client/Client+Base.swift, Client/Client+<Namespace>.swift      (one trait per API group)
#     Operations/Operations+Base.swift, Operations/Operations+<Namespace>.swift
#     Components/Components+Base.swift, Components/Components+<Namespace>.swift  (<Method>Response types)
#   where <Namespace> is a group such as Chat or a namespace below it such as AdminConversations.
#     Models/<Name>.swift, Models/Typealiases.swift                   (shared models, also used by events)
#     RESTAPIs/<Trait>.swift                                          (protocols of the APIs in scripts/rest_apis)
#   The other code of those APIs also goes to files named after their trait, such as Client/Client+SCIMAPI.swift.
#   Sources/SlackApp/Events/Generated/
#     <Name>Event.swift, Event.swift                                  (events, behind the Events trait)
#   Tests/SlackClientTests/Generated/ResponseFixtureDecoders.swift   (for scripts/check_fixtures.rb)
#
# It also updates the list of Web API traits in Package.swift.
#
# Usage: process_webapi.rb <generator output dir> <openapi.json>

require 'fileutils'
require 'json'
require 'set'
require_relative 'lib/rest_apis'
require_relative 'lib/swift_declarations'

# Repository sources are UTF-8; do not depend on the caller's locale.
Encoding.default_external = Encoding::UTF_8

ROOT_DIR = File.expand_path('..', __dir__)

class UnknownAPIGroupError < StandardError; end

# The top-level Web API groups advertised by upstream slack-api-ref. Keeping this data in the vendor
# instead of a hand-maintained list lets a newly added Slack group participate in generation automatically.
module APIGroups
  VENDOR_GROUPS_DIRECTORY = File.join(ROOT_DIR, 'vendor/slack-api-ref/groups')
  # Generated names whose prefix is not the group name.
  PREFIX_ALIASES = { 'slacklists' => 'lists' }.freeze
  # Trait and file names spell some groups differently from `capitalize`.
  DISPLAY_NAMES = { 'dnd' => 'DND', 'oauth' => 'OAuth', 'openid' => 'OpenID', 'rtm' => 'RTM' }.freeze
  # Method name prefixes whose second segment is a version or protocol rather than a namespace, so their
  # methods stay in their group's file: `oauth.v2.access` goes to OAuth, not OAuthV2.
  UNNAMESPACED_PREFIXES = %w[oauth.v2 openid.connect].to_set.freeze

  module_function

  def all(directory = VENDOR_GROUPS_DIRECTORY)
    @all ||= {}
    @all[directory] ||= begin
      groups = Dir.glob(File.join(directory, '**', '*.json')).filter_map do |path|
        JSON.parse(File.read(path))['name']&.split('.')&.first
      end
      raise "No API groups found in #{directory}" if groups.empty?

      groups.uniq
    end
  end

  # The group of a generated name such as `chatPostMessage`, `ChatPostMessage` or `ChatPostMessageResponse`.
  def group_for(name, groups: all)
    normalized = name.downcase
    PREFIX_ALIASES.each { |prefix, group| return group if normalized.start_with?(prefix) }
    groups.find { |group| normalized.start_with?(group.downcase) } or
      raise UnknownAPIGroupError, "Unable to determine Slack API group for #{name}"
  end

  def display_name(group)
    DISPLAY_NAMES.fetch(group) { group.capitalize }
  end

  def trait(group)
    "WebAPI_#{display_name(group)}"
  end
end

# Updates the generated list of Web API traits in Package.swift.
module PackageTraits
  module_function

  def update(package_file, groups)
    content = File.read(package_file)
    traits = groups.sort.map { |group| "    \"#{APIGroups.trait(group)}\"," }.join("\n")
    section = <<~SWIFT.strip
      // BEGIN: Generated WebAPI traits - Do not edit manually
      let webAPITraits: [String] = [
      #{traits}
      ]

      var traits: [Trait] = webAPITraits.map { .trait(name: $0) }
      // END: Generated WebAPI traits
    SWIFT
    pattern = %r{// BEGIN: Generated WebAPI traits.*?// END: Generated WebAPI traits}m
    raise "#{package_file} has no generated WebAPI traits section" unless content.match?(pattern)

    File.write(package_file, content.sub(pattern) { section })
    puts "Updated Package.swift with #{groups.size} WebAPI traits"
  end
end

# Writes files and removes the ones a previous run left behind.
class OutputDirectory
  def initialize(path)
    @path = path
    @written = Set.new
  end

  def write(relative, content)
    path = File.join(@path, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
    @written << File.expand_path(path)
  end

  # Deletes .swift files under the directory that this run did not write.
  def remove_stale_files
    Dir.glob(File.join(@path, '**', '*.swift')).each do |path|
      File.delete(path) unless @written.include?(File.expand_path(path))
    end
  end
end

class WebAPIProcessor
  GENERATED_HEADER = "// Generated by swift-openapi-generator, do not modify.\n"
  # Names a top-level typealias must not take: common Swift standard library and Foundation types.
  RESERVED_NAMES = %w[
    Any Array Bool Character Codable Data Date Decoder Dictionary Double Encoder Error Float Int Never Optional
    Range Result Set String Task Type URL UUID
  ].to_set.freeze

  def initialize(input_directory, openapi_path, client_directory:, events_directory:, tests_directory:, package_file:)
    @input_directory = input_directory
    @openapi = JSON.parse(File.read(openapi_path))
    @client = OutputDirectory.new(client_directory)
    @events = OutputDirectory.new(events_directory)
    @tests = OutputDirectory.new(tests_directory)
    @package_file = package_file
  end

  def run
    header, declarations = read_types
    @header = header.join
    protocol, protocol_extension = declarations.select { |declaration| declaration.name == 'APIProtocol' }

    write_api_protocol(protocol, protocol_extension)
    write_declaration_file('Servers.swift', declarations.find { |declaration| declaration.name == 'Servers' })
    write_components(declarations.select { |declaration| declaration.name == 'Components' })
    write_operations(declarations.find { |declaration| declaration.name == 'Operations' })
    groups = write_client
    PackageTraits.update(@package_file, groups)
    check_rest_api_traits
    write_rest_api_protocols(protocol, protocol_extension)
    write_response_decoders

    @client.remove_stale_files
    @events.remove_stale_files
    @tests.remove_stale_files
  end

  private

  # Imports without the access level that the generator adds, as the rest of the package imports them.
  def read_lines(name)
    File.readlines(File.join(@input_directory, name)).map { |line| line.sub(/\A((?:@\w+(?:\(\w+\))? )*)public import /, '\\1import ') }
  end

  # [header, declarations] of the types, which the generator splits into Types.swift and one
  # Types+<Namespace>.swift file per namespace, each with the same imports.
  def read_types
    header, declarations = SwiftDeclarations.split(read_lines('Types.swift'), indent: 0)
    Dir.glob('Types+*.swift', base: @input_directory).sort.each do |name|
      declarations += SwiftDeclarations.split(read_lines(name), indent: 0).last
    end
    [header, declarations]
  end

  def write_declaration_file(name, declaration)
    @client.write(name, @header + declaration.text)
  end

  # The APIs of scripts/rest_apis.
  def rest_apis
    @openapi.fetch('x-rest-apis', [])
  end

  def web_api_paths
    @web_api_paths ||= RESTAPIDocument.web_api_paths(@openapi)
  end

  # The entry of `x-rest-apis` whose operation generates `name` (`scimUsersList` or `ScimUsersList`), or nil.
  def rest_api(name)
    @rest_apis_by_operation ||= rest_apis.flat_map { |api| api['operations'].map { |id| [id.downcase, api] } }.to_h
    @rest_apis_by_operation[name.downcase]
  end

  # The package trait of a generated operation or response type name.
  def trait(name)
    rest_api(name)&.fetch('trait') || APIGroups.trait(APIGroups.group_for(name))
  end

  def response_type(path_item)
    path_item.dig('post', 'responses', '200', 'content', 'application/json', 'schema', '$ref').split('/').last
  end

  # The file that holds a method's generated declarations, given its operation or response type name:
  # `Admin` for `admin.analytics.getFile`'s group, plus the namespace below the group when the method has
  # one, such as `AdminConversations` for `admin.conversations.setTeams`. SwiftFormat's run time grows
  # faster than a file's length, so one file for all ~100 `admin.*` methods took most of `make generate`.
  def file_name(name)
    api = rest_api(name)
    return api['trait'] if api

    @file_names ||= web_api_paths.each_with_object({}) do |(path, item), names|
      segments = path.delete_prefix('/').split('.')
      operation_id = item.dig('post', 'operationId')
      file = APIGroups.display_name(APIGroups.group_for(operation_id))
      if segments.size > 2 && !APIGroups::UNNAMESPACED_PREFIXES.include?(segments.first(2).join('.'))
        file += segments[1][0].upcase + segments[1][1..]
      end
      [operation_id, response_type(item)].each do |key|
        if names.fetch(key.downcase, file) != file
          raise "#{key} belongs to both #{names[key.downcase]} and #{file}; give it one file"
        end

        names[key.downcase] = file
      end
    end
    @file_names.fetch(name.downcase) { raise "No Web API method generates #{name}" }
  end

  # ---------------------------------------------------------------- APIProtocol

  # APIProtocol with every requirement and convenience overload behind its group's trait.
  def write_api_protocol(protocol, protocol_extension)
    content = [protocol, protocol_extension].map { |declaration| with_member_traits(declaration) }.join("\n")
    @client.write('APIProtocol.swift', @header.sub(GENERATED_HEADER, "#{GENERATED_HEADER}// swiftformat:disable all\n") + content)
  end

  # The declaration with consecutive members of one API group wrapped in `#if <trait>`.
  def with_member_traits(declaration)
    _, members = SwiftDeclarations.split(SwiftDeclarations.body(declaration), indent: 4)
    members = members.reject { |member| rest_api(member.name) }
    opening = declaration.lines.take_while { |line| SwiftDeclarations.comment?(line) }
    opening << declaration.lines[opening.size]
    body = members.chunk_while { |a, b| trait(a.name) == trait(b.name) }.map do |chunk|
      "    #if #{trait(chunk.first.name)}\n#{chunk.map(&:text).join}    #endif\n"
    end
    opening.join + body.join + "}\n"
  end

  # ---------------------------------------------------------------- Components

  # `components`: the `Components` enum and its extensions, one per namespace such as `Schemas`.
  def write_components(components)
    sections = components.flat_map { |declaration| SwiftDeclarations.split(SwiftDeclarations.body(declaration), indent: 4).last }
    schemas_section = sections.find { |section| section.name == 'Schemas' } or raise 'Components has no Schemas'
    _, schemas = SwiftDeclarations.split(SwiftDeclarations.body(schemas_section), indent: 8)

    aliases_by_class = {}
    collect_java_decode_aliases(@openapi.fetch('components').fetch('schemas'), aliases_by_class)
    schemas.each { |schema| add_java_decode_aliases(schema.lines, aliases_by_class) }
    schemas = write_rest_api_schemas(schemas)
    responses, events, models, aliases = classify(schemas)
    @client.write('Components/Components+Base.swift', components_base(aliases))
    write_responses(responses)
    write_models(models)
    write_events(events)
  end

  # OpenAPI Generator synthesizes Codable using only the canonical keys. Add a
  # decoder where java-slack-sdk explicitly accepts aliases, leaving encoding synthesized.
  def add_java_decode_aliases(lines, aliases_by_class)
    lines.each_index.reverse_each do |index|
      match = lines[index].match(/^([ ]*)\/\/\/ java-slack-sdk decode aliases for ([\w.]+)\.$/)
      next unless match

      indent, java_class = match.captures
      start = index + 1
      start += 1 while SwiftDeclarations.comment?(lines.fetch(start))
      raise "Expected generated struct for #{java_class}" unless lines.fetch(start).start_with?("#{indent}public struct ")

      finish = (start + 1...lines.size).find { |line_index| lines[line_index] == "#{indent}}\n" }
      body = lines[(start + 1)...finish].map { |line| line.delete_prefix("#{indent}    ") }.join
      keys = body[/^public enum CodingKeys: String, CodingKey \{\n(.*?)^\}/m, 1]
      raise "Missing CodingKeys for #{java_class}" unless keys

      aliases = aliases_by_class.fetch(java_class)
      assignments = keys.scan(/^    case (\w+)(?: = "([^"]+)")?$/).map do |member, key|
        type = body[/^public var #{Regexp.escape(member)}: (.+)\?$/, 1]
        raise "Expected optional member #{java_class}.#{member}" unless type

        alternate_calls = aliases.fetch(key || member, []).map do |name|
          "alternate.decodeIfPresent(#{type}.self, forKey: .#{name})"
        end
        calls = ["container.decodeIfPresent(#{type}.self, forKey: .#{member})", *alternate_calls]
        "    self.#{member} = try #{calls.join(' ?? ')}"
      end
      names = aliases.values.flatten.uniq
      raise "Invalid Swift coding key for #{java_class}" unless names.all? { |name| name.match?(/\A[A-Za-z_]\w*\z/) }

      decoder = <<~SWIFT
        private enum AlternateCodingKeys: String, CodingKey {
        #{names.map { |name| "    case `#{name}`" }.join("\n")}
        }
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let alternate = try decoder.container(keyedBy: AlternateCodingKeys.self)
        #{assignments.join("\n")}
        }
      SWIFT
      lines.insert(finish, *decoder.lines.map { |line| "#{indent}    #{line}" })
    end
  end

  def collect_java_decode_aliases(value, result)
    case value
    when Hash
      if (aliases = value['x-java-decode-aliases'])
        java_class = value.fetch('description').delete_prefix('java-slack-sdk decode aliases for ').delete_suffix('.')
        result[java_class] = aliases
      end
      value.each_value { |child| collect_java_decode_aliases(child, result) }
    when Array
      value.each { |child| collect_java_decode_aliases(child, result) }
    end
  end

  # One file per API of scripts/rest_apis with its schemas and their top-level typealiases, behind the API's trait.
  # Returns the other schemas.
  def write_rest_api_schemas(schemas)
    rest_apis.each do |api|
      own, schemas = schemas.partition { |schema| api['schemas'].include?(schema.name) }
      missing = api['schemas'] - own.map(&:name)
      raise "No Swift type was generated for #{missing.join(', ')}" unless missing.empty?

      names = own.map(&:name).sort
      check_typealias_names(names)
      @client.write("Components/Components+#{api['trait']}.swift",
                    "#{@header}\n#if #{api['trait']}\nextension Components.Schemas {\n#{own.map(&:text).join}}\n" \
                    "#{own.map { |schema| accessors(schema) + dictionary_subscripts(schema) }.join}\n" \
                    "#{names.map { |name| "public typealias #{name} = Components.Schemas.#{name}\n" }.join}#endif\n")
    end
    schemas
  end

  # Splits the schema declarations into responses, events, shared models and the typealiases that
  # typeOverrides emits for SlackBlockKit types.
  def classify(schemas)
    response_names = web_api_paths.values.map { |path_item| response_type(path_item) }.to_set
    event_names = @openapi.fetch('x-slack-events').keys.to_set
    aliases, types = schemas.partition { |schema| schema.text.match?(/^ {8}public typealias /) }
    responses = types.select { |schema| response_names.include?(schema.name) }
    events = types.select { |schema| event_names.include?(schema.name) }
    [responses, events, types - responses - events, aliases]
  end

  def components_base(aliases)
    <<~SWIFT
      #{@header}/// Types generated from the components section of the OpenAPI document.
      public enum Components {
          /// Types generated from the `#/components/schemas` section of the OpenAPI document.
          public enum Schemas {
      #{aliases.map(&:text).join}    }
      }
    SWIFT
  end

  # `<Method>Response` types, one file per API namespace behind its group's trait.
  def write_responses(responses)
    responses.group_by { |schema| [APIGroups.group_for(schema.name), file_name(schema.name)] }.sort.each do |(group, file), schemas|
      @client.write("Components/Components+#{file}.swift",
                    "#{@header}\n#if #{APIGroups.trait(group)}\nextension Components.Schemas {\n" \
                    "#{schemas.map(&:text).join}}\n#{schemas.map { |schema| dictionary_subscripts(schema) }.join}" \
                    "#endif\n")
    end
  end

  # Shared models, one file each, and a top-level typealias for each so apps can write `User`.
  def write_models(models)
    models.each do |schema|
      @client.write("Models/#{schema.name}.swift",
                    "#{@header}\nextension Components.Schemas {\n#{schema.text}}\n#{accessors(schema)}#{dictionary_subscripts(schema)}")
    end
    names = models.map(&:name).sort
    check_typealias_names(names)
    aliases = names.map { |name| "public typealias #{name} = Components.Schemas.#{name}\n" }
    @client.write('Models/Typealiases.swift', "#{GENERATED_HEADER}\n#{aliases.join}")
  end

  # Read-only properties for the alternatives of a `oneOf` or `anyOf` schema, named by its `x-swift-accessors`
  # (scripts/handwritten_schemas.yml): `value.html` instead of `if case let .case1(html) = value`.
  def accessors(schema)
    names = @openapi.dig('components', 'schemas', schema.name, 'x-swift-accessors') or return ''
    any_of = schema.text.scan(/^ {12}public var (value\d+): (.+)\?$/)
    cases = schema.text.scan(/^ {12}case ([A-Za-z_][A-Za-z_0-9]*)\((.+)\)$/) + any_of
    raise "#{schema.name}: #{names.size} accessors for #{cases.size} cases" unless names.size == cases.size

    properties = names.zip(cases).filter_map do |name, (case_name, type)|
      next unless name

      value = any_of.empty? ? "if case let .#{case_name}(value) = self { value } else { nil }" : case_name
      "    public var #{name}: #{type}? {\n        #{value}\n    }\n"
    end
    "\nextension Components.Schemas.#{schema.name} {\n#{properties.join("\n")}}\n"
  end

  # `subscript(key:)` for every generated struct that only wraps a typed `additionalProperties` dictionary (a
  # Java `Map<String, T>`), so `profile.fields?["Xf1"]` reads like a dictionary lookup. Returns Swift source.
  def dictionary_subscripts(schema)
    dictionary_wrappers(schema, "Components.Schemas.#{schema.name}", 8).map do |type_name, value_type|
      "\nextension #{type_name} {\n" \
        "    public subscript(key: Swift.String) -> #{value_type}? {\n" \
        "        additionalProperties[key]\n" \
        "    }\n}\n"
    end.join
  end

  # [[qualified type name, value type]] of the dictionary wrappers among `declaration` (declared at `indent`)
  # and the types nested in it.
  def dictionary_wrappers(declaration, type_name, indent)
    _, members = SwiftDeclarations.split(SwiftDeclarations.body(declaration), indent: indent + 4)
    properties = members.select { |member| member.text.match?(/^ {#{indent + 4}}public var /) }
    wrappers = []
    if properties.map(&:name) == ['additionalProperties'] &&
       (value_type = properties.first.text[/public var additionalProperties: \[(?:Swift\.)?String: (.+)\]$/, 1])
      wrappers << [type_name, value_type]
    end
    members.each do |member|
      next unless member.text.match?(/^ {#{indent + 4}}(?:@frozen )?public (?:struct|enum) /)

      wrappers.concat(dictionary_wrappers(member, "#{type_name}.#{member.name}", indent + 4))
    end
    wrappers
  end

  # Fails when a top-level typealias would clash with a standard type or another module's public type.
  def check_typealias_names(names)
    taken = RESERVED_NAMES | handwritten_public_types
    clashes = names.select { |name| taken.include?(name) }
    raise "Shared model names clash with existing top-level types: #{clashes.join(', ')}" unless clashes.empty?
  end

  # Public top-level type names declared in hand-written sources of every module.
  def handwritten_public_types
    Dir.glob(File.join(ROOT_DIR, 'Sources', '**', '*.swift')).reject { |path| path.include?('/Generated/') }
       .each_with_object(Set.new) do |path, names|
      File.read(path).scan(/^public (?:struct|enum|class|actor|protocol|typealias) (\w+)/) { |(name)| names << name }
    end
  end

  # ---------------------------------------------------------------- Events

  # One file per event in SlackApp, behind the Events trait, conforming to SlackEvent.
  def write_events(events)
    events.each do |schema|
      @events.write("#{schema.name}.swift", <<~SWIFT)
        #if Events
        #{@header}import SlackClient

        extension Components.Schemas {
        #{schema.text}}

        public typealias #{schema.name} = Components.Schemas.#{schema.name}

        extension Components.Schemas.#{schema.name}: SlackEvent {}
        #{dictionary_subscripts(schema)}#endif
      SWIFT
    end
    @events.write('Event.swift', EventEnum.new(@openapi.fetch('x-slack-events')).source)
  end

  # ---------------------------------------------------------------- REST APIs

  def check_rest_api_traits
    manifest = File.read(@package_file)
    missing = rest_apis.map { |api| api['trait'] }.reject { |trait| manifest.include?(".trait(name: \"#{trait}\"") }
    raise "#{@package_file} does not declare the traits #{missing.join(', ')}" unless missing.empty?
  end

  # `scimUsersList` => "usersList"
  def method_name(api, operation_id)
    name = operation_id.delete_prefix(api['operation_prefix'])
    name[0].downcase + name[1..]
  end

  # The declaration with the API's operations called without their prefix. Only method names have parentheses
  # after them, and the types are upper camel case (`Operations.ScimUsersList`).
  def without_operation_prefix(api, text)
    api['operations'].reduce(text) { |result, id| result.gsub(/(?<![\w.(])#{id}\((?=\S|$)/, "#{method_name(api, id)}(") }
  end

  # `SCIMAPIProtocol`, its convenience overloads, and the conformances of the generated client and of the API's
  # hand-written public client, which forwards to the generated one.
  def write_rest_api_protocols(protocol, protocol_extension)
    requirements, overloads = [protocol, protocol_extension].map do |declaration|
      SwiftDeclarations.split(SwiftDeclarations.body(declaration), indent: 4).last
    end
    rest_apis.each do |api|
      name = "#{api['trait']}Protocol"
      own = [requirements, overloads].map do |members|
        without_operation_prefix(api, members.select { |member| rest_api(member.name) == api }.map(&:text).join)
      end
      forwards = api['operations'].map do |id|
        type = "Operations.#{id[0].upcase}#{id[1..]}"
        "    public func #{method_name(api, id)}(_ input: #{type}.Input) async throws -> #{type}.Output {\n" \
          "        try await client.#{method_name(api, id)}(input)\n    }\n"
      end
      @client.write("RESTAPIs/#{api['trait']}.swift", <<~SWIFT)
        #{@header}
        #if #{api['trait']}
        /// The operations of ``#{api['client']}``.
        public protocol #{name}: Sendable {
        #{own[0]}}

        extension #{name} {
        #{own[1]}}

        extension Client: #{name} {}

        extension #{api['client']}: #{name} {
        #{forwards.join("\n")}}

        extension #{api['client']} {
            /// The server URL that Slack documents.
            public static let defaultServerURL = URL(string: "#{api['server']}")!
        }
        #endif
      SWIFT
    end
  end

  # ---------------------------------------------------------------- Fixture decoders

  # Method name => decoder of its response type, for FixtureDecodingTests.
  def write_response_decoders
    by_trait = web_api_paths.sort.group_by do |_, item|
      APIGroups.trait(APIGroups.group_for(response_type(item)))
    end
    sections = by_trait.map do |trait, paths|
      assignments = paths.map do |path, item|
        "    decoders[\"#{path.delete_prefix('/')}\"] = { try JSONDecoder().decode(Components.Schemas.#{response_type(item)}.self, from: $0) }\n"
      end
      "    #if #{trait}\n#{assignments.join}    #endif\n"
    end
    sections += rest_apis.map do |api|
      assignments = api['fixtures'].keys.map do |name|
        "    decoders[\"#{name}\"] = { try JSONDecoder().decode(Components.Schemas.#{name}.self, from: $0) }\n"
      end
      "    #if #{api['trait']}\n#{assignments.join}    #endif\n"
    end
    @tests.write('ResponseFixtureDecoders.swift', <<~SWIFT)
      // Generated by scripts/process_webapi.rb, do not modify.
      import Foundation
      import SlackClient

      /// Decodes the response of each generated Web API method, by method name, and of the APIs in
      /// scripts/rest_apis, by schema name.
      let responseFixtureDecoders: [String: @Sendable (Data) throws -> Any] = {
          var decoders: [String: @Sendable (Data) throws -> Any] = [:]
      #{sections.join}    return decoders
      }()
    SWIFT
  end

  # ---------------------------------------------------------------- Operations

  def write_operations(operations)
    opening = operations.lines.take_while { |line| SwiftDeclarations.comment?(line) }
    @client.write('Operations/Operations+Base.swift', "#{@header}#{opening.join}public enum Operations {}\n")
    _, members = SwiftDeclarations.split(SwiftDeclarations.body(operations), indent: 4)
    members.group_by { |member| [trait(member.name), file_name(member.name)] }.sort.each do |(trait, file), group_members|
      @client.write("Operations/Operations+#{file}.swift",
                    "#{@header}\n#if #{trait}\nextension Operations {\n" \
                    "#{group_members.map(&:text).join}}\n#endif\n")
    end
  end

  # ---------------------------------------------------------------- Client

  # Client+Base.swift keeps the stored properties and initializer; each API namespace's methods go to an
  # extension behind its group's trait. Returns the API groups.
  def write_client
    header, declarations = SwiftDeclarations.split(read_lines('Client.swift'), indent: 0)
    client = declarations.find { |declaration| declaration.name == 'Client' } or raise 'Client.swift has no Client'
    opening = client.lines.take_while { |line| SwiftDeclarations.comment?(line) }
    opening << client.lines[opening.size]
    _, members = SwiftDeclarations.split(SwiftDeclarations.body(client), indent: 4)
    methods, base = members.partition { |member| member.text.match?(/^ {4}internal func /) }

    # Extensions in other files use these, so they cannot stay private.
    base_text = base.map { |member| member.text.gsub(/^    private (let|var) /, '    internal \1 ') }.join
    @client.write('Client/Client+Base.swift', header.join + opening.join + base_text + "}\n")

    methods.group_by { |method| [trait(method.name), file_name(method.name)] }.sort.each do |(trait, file), file_methods|
      text = file_methods.map(&:text).join
      api = rest_api(file_methods.first.name)
      text = without_operation_prefix(api, text) if api
      @client.write("Client/Client+#{file}.swift",
                    "#if #{trait}\n#{header.join}\nextension Client {\n#{text}}\n#endif\n")
    end
    methods.reject { |method| rest_api(method.name) }.map { |method| APIGroups.group_for(method.name) }.uniq
  end
end

# The `Event` enum that decodes any generated event by its `type` (and, for messages, `subtype`).
#
# Its members avoid a `switch` with one payload-binding arm per event where they can: in debug builds
# every arm gets its own stack slots, so such a `switch` needs a frame of hundreds of kilobytes, which
# overflows the 512 KB stack of a Swift concurrency thread. Decoding goes through per-event closures,
# and `==` and `hash(into:)` go through `payload`.
class EventEnum
  # `events`: schema name => { "type" => ..., "subtype" => ... } (openapi.json `x-slack-events`).
  def initialize(events)
    @events = events.sort.to_h
  end

  def source
    <<~SWIFT
      #if Events
      import Foundation

      /// Polymorphic event type that can decode any Slack event based on the type field
      public enum Event: Decodable, Hashable, Sendable {
      #{@events.keys.map { |name| "    case #{case_name(name)}(#{name})" }.join("\n")}
          case unsupported(String)

          public init(from decoder: Decoder) throws {
              let container = try decoder.container(keyedBy: CodingKeys.self)
              let type = try container.decode(String.self, forKey: .type)

              // Each event decodes in its own closure. A `switch` with an arm per event would give this
              // initializer a stack frame that overflows a Swift concurrency thread in debug builds.
              if let decoders = Self.subtypeDecoders[type] {
                  let subtype = try decoder.container(keyedBy: SubtypeCodingKeys.self)
                      .decodeIfPresent(String.self, forKey: .subtype)
                  if let decode = decoders[subtype] {
                      self = try decode(decoder)
                  } else if let subtype {
                      self = .unsupported("\\(type) - \\(subtype)")
                  } else {
                      self = .unsupported(type)
                  }
              } else if let decode = Self.decoders[type] {
                  self = try decode(decoder)
              } else {
                  self = .unsupported(type)
              }
          }

          private typealias Decode = @Sendable (any Decoder) throws -> Event

          /// Decoders for event types without subtypes, keyed by `type`.
          private static let decoders: [String: Decode] = #{dictionary_literal(plain_decoders)}

          /// Decoders for event types with subtypes, keyed by `type` and then `subtype` (`nil` for none).
          private static let subtypeDecoders: [String: [String?: Decode]] = #{dictionary_literal(subtype_decoders)}

          /// Returns the contained event as a SlackEvent
          public var payload: (any SlackEvent)? {
              switch self {
      #{@events.keys.map { |name| "        case .#{case_name(name)}(let event):\n            return event" }.join("\n")}
              case .unsupported:
                  return nil
              }
          }

          // `==` and `hash(into:)` compare `payload`, whose type identifies the case, instead of being
          // synthesized as a `switch` over every case.
          public static func == (lhs: Event, rhs: Event) -> Bool {
              switch (lhs.payload, rhs.payload) {
              case let (lhsPayload?, rhsPayload?):
                  return AnyHashable(lhsPayload) == AnyHashable(rhsPayload)
              case (nil, nil):
                  guard case let .unsupported(lhsType) = lhs, case let .unsupported(rhsType) = rhs else { return false }
                  return lhsType == rhsType
              default:
                  return false
              }
          }

          public func hash(into hasher: inout Hasher) {
              if let payload {
                  hasher.combine(AnyHashable(payload))
              } else if case let .unsupported(type) = self {
                  hasher.combine(type)
              }
          }

          private enum CodingKeys: String, CodingKey {
              case type
          }

          private enum SubtypeCodingKeys: String, CodingKey {
              case subtype
          }
      }
      #endif
    SWIFT
  end

  private

  # `IMCloseEvent` => "imClose", `ChannelIDChangedEvent` => "channelIdChanged"
  def case_name(schema_name)
    words = schema_name.delete_suffix('Event').gsub('ID', 'Id').gsub('IM', 'Im').scan(/[A-Z][a-z0-9]*/)
    words.first.downcase + words.drop(1).join
  end

  # `type` => events with that type, raising when several events share a type and subtype: they would
  # be duplicate keys in a decoder table, which traps when the table is first used.
  def events_by_type
    @events_by_type ||= @events.group_by { |_, event| event['type'] }.sort.to_h.each do |type, events|
      events.group_by { |_, event| event['subtype'] }.each do |subtype, duplicates|
        next if duplicates.size == 1

        names = duplicates.map(&:first).join(', ')
        raise "several events have type #{type} and #{subtype ? "subtype #{subtype}" : 'no subtype'}: #{names}"
      end
    end
  end

  # A Swift dictionary literal of `entries` (lines indented for the enum's members), or `[:]` when empty.
  def dictionary_literal(entries)
    entries.empty? ? '[:]' : "[\n#{entries.join("\n")}\n    ]"
  end

  def decoder(name)
    "{ try .#{case_name(name)}(#{name}(from: $0)) }"
  end

  # One `"<type>": <decoder>,` entry per event type without subtypes.
  def plain_decoders
    events_by_type.reject { |_, events| events.any? { |_, event| event['subtype'] } }.map do |type, events|
      "        \"#{type}\": #{decoder(events[0][0])},"
    end
  end

  # One `"<type>": [<subtype>: <decoder>, ...],` entry per event type with subtypes; an event without
  # a subtype is keyed by `nil`.
  def subtype_decoders
    events_by_type.select { |_, events| events.any? { |_, event| event['subtype'] } }.map do |type, events|
      entries = events.sort_by { |_, event| event['subtype'] || '' }.map do |name, event|
        key = event['subtype'] ? "\"#{event['subtype']}\"" : 'nil'
        "            #{key}: #{decoder(name)},"
      end
      ["        \"#{type}\": [", *entries, '        ],'].join("\n")
    end
  end
end

if $PROGRAM_NAME == __FILE__
  unless ARGV.size == 2
    warn 'Usage: process_webapi.rb <generator output dir> <openapi.json>'
    exit 1
  end

  WebAPIProcessor.new(
    ARGV[0], ARGV[1],
    client_directory: File.join(ROOT_DIR, 'Sources/SlackClient/WebAPI/Generated'),
    events_directory: File.join(ROOT_DIR, 'Sources/SlackApp/Events/Generated'),
    tests_directory: File.join(ROOT_DIR, 'Tests/SlackClientTests/Generated'),
    package_file: File.join(ROOT_DIR, 'Package.swift')
  ).run
end
