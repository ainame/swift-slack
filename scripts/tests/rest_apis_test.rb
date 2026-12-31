# frozen_string_literal: true

require 'minitest/autorun'
require_relative 'java_test_support'
require_relative '../generate_webapi'
require_relative '../process_webapi'

class RESTAPIDocumentTest < Minitest::Test
  OK = { 'content' => { 'application/json' => { 'schema' => { '$ref' => '#/components/schemas/Thing' } } } }.freeze
  DOCUMENT = {
    'servers' => [{ 'url' => 'https://api.example.com/v1' }],
    'x-swift-trait' => 'ThingAPI',
    'x-swift-client' => 'ThingClient',
    'x-operation-prefix' => 'thing',
    'x-schema-prefix' => 'Thing',
    'paths' => {
      '/things/{id}' => {
        'parameters' => [{ '$ref' => '#/components/parameters/id' }],
        'get' => { 'operationId' => 'thingGet', 'responses' => { '200' => OK, 'default' => { '$ref' => '#/components/responses/Error' } } },
        'delete' => { 'operationId' => 'thingDelete', 'responses' => {} },
      },
    },
    'components' => {
      'parameters' => { 'id' => { 'name' => 'id', 'in' => 'path' } },
      'responses' => { 'Error' => { 'description' => 'Failed' } },
      'schemas' => { 'Thing' => { 'type' => 'object' } },
    },
  }.freeze

  def document(changes = {})
    RESTAPIDocument.new(DOCUMENT.merge(changes), 'thing.yml')
  end

  def test_merges_paths_with_inlined_parameters_and_responses
    openapi = { 'paths' => { 'api.test' => { 'post' => { 'operationId' => 'apiTest' } } } }
    document.merge_into(openapi)

    path = openapi.dig('paths', '/things/{id}')
    assert_equal [{ 'name' => 'id', 'in' => 'path' }], path['parameters']
    assert_equal({ 'description' => 'Failed' }, path.dig('get', 'responses', 'default'))
    assert_equal %w[thingGet thingDelete], openapi['x-rest-apis'][0]['operations']
    assert_equal ['api.test'], RESTAPIDocument.web_api_paths(openapi).keys
  end

  def test_fixtures_are_checked_against_the_response_of_their_operation
    assert_equal({ 'Thing' => 'thing/one' }, document('x-java-fixtures' => { 'thingGet' => 'thing/one' }).summary['fixtures'])
    error = assert_raises(RuntimeError) { document('x-java-fixtures' => { 'thingList' => 'x' }).summary }
    assert_match(/unknown operation thingList/, error.message)
  end

  def test_rejects_clashing_paths_and_unprefixed_schemas
    assert_raises(RuntimeError) { document.merge_into({ 'paths' => { '/things/{id}' => {} } }) }
    error = assert_raises(RuntimeError) { document('components' => DOCUMENT['components'].merge('schemas' => { 'User' => {} })) }
    assert_match(/must start with Thing: User/, error.message)
    error = assert_raises(RuntimeError) { document('x-operation-prefix' => 'other') }
    assert_match(/must start with other: thingGet, thingDelete/, error.message)
  end
end

class RESTAPIGenerationTest < Minitest::Test
  def openapi
    @@openapi ||= capture_io { @built, = build_openapi([], Set.new, [], rest_apis: RESTAPIDocument.load_all) } && @built
  end

  def test_scim_keys_are_camel_case_and_extensions_use_their_urn
    user = openapi.dig('components', 'schemas', 'SCIMUser', 'properties')

    assert user.key?('userName')
    assert_equal '#/components/schemas/SCIMEnterpriseUser',
                 user.dig('urn:ietf:params:scim:schemas:extension:enterprise:2.0:User', '$ref')
    assert_equal '#/components/schemas/SCIMUser',
                 openapi.dig('components', 'schemas', 'SCIMUserList', 'properties', 'Resources', 'items', '$ref')
  end

  def test_operations_belong_to_the_trait_of_their_api
    processor = WebAPIProcessor.allocate
    processor.instance_variable_set(:@openapi, openapi)

    assert_equal 'SCIMAPI', processor.send(:trait, 'ScimUsersList')
    assert_equal 'AuditLogsAPI', processor.send(:file_name, 'auditLogsGetLogs')
    assert_equal 'WebAPI_Chat', processor.send(:trait, 'chatPostMessage')
  end
end

class OperationPrefixTest < Minitest::Test
  API = { 'operation_prefix' => 'scim', 'operations' => %w[scimUsersList scimUsersGet] }.freeze

  def test_only_method_names_lose_the_prefix
    source = <<~SWIFT
      /// - Remark: Generated from `#/paths//Users/get(scimUsersList)`.
      public func scimUsersList(
          query: Operations.ScimUsersList.Input.Query
      ) async throws { try await scimUsersList(Operations.ScimUsersList.Input(query: query)) }
    SWIFT

    assert_equal source.gsub('func scimUsersList(', 'func usersList(').gsub('await scimUsersList(', 'await usersList('),
                 WebAPIProcessor.allocate.send(:without_operation_prefix, API, source)
  end
end

class KeyConstantTest < Minitest::Test
  include JavaTestSupport

  def test_serialized_name_constants_resolve_in_other_classes
    write_java('com/example/Keys.java', 'package com.example; public class Keys { public static final String A = "urn:a"; }')
    write_java('com/example/Foo.java', <<~JAVA)
      package com.example;
      public class Foo { @SerializedName(Keys.A) private String a; private String someName; }
    JAVA
    index = build_index.resolve_key_constants.keep_field_names('com.example')

    assert_equal %w[urn:a someName], index.fully_qualified('com.example.Foo').fields.map(&:json_key)
  end

  def test_unknown_constant_raises
    write_java('com/example/Foo.java', 'package com.example; public class Foo { @SerializedName(Keys.A) private String a; }')

    assert_match(/cannot resolve @SerializedName\(Keys\.A\)/, assert_raises(RuntimeError) { build_index.resolve_key_constants }.message)
  end
end
