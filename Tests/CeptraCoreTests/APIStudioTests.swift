import CeptraCore
import Foundation
import XCTest

final class APIStudioTests: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeTempDir(_ suffix: String = "api-studio") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ceptra-\(suffix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    // MARK: - 1. Postman v2.1 Collection & Environment Import / Export

    func testPostmanV21CollectionImportAndRoundTripExport() throws {
        let postmanJSON = #"""
        {
          "info": {
            "_postman_id": "11111111-2222-3333-4444-555555555555",
            "name": "Orders API",
            "description": "Core ordering endpoints",
            "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json"
          },
          "auth": {
            "type": "bearer",
            "bearer": [{ "key": "token", "value": "{{authToken}}", "type": "string" }]
          },
          "variable": [
            { "key": "baseUrl", "value": "https://api.orders.test" }
          ],
          "item": [
            {
              "name": "Auth",
              "item": [
                {
                  "name": "Login",
                  "event": [
                    {
                      "listen": "test",
                      "script": {
                        "type": "text/javascript",
                        "exec": [
                          "pm.test('Status 200', function () { pm.response.to.have.status(200); });",
                          "pm.expect(pm.response.responseTime).to.be.below(800);",
                          "const jsonData = pm.response.json();",
                          "pm.environment.set('authToken', jsonData.data.token);"
                        ]
                      }
                    }
                  ],
                  "request": {
                    "auth": { "type": "noauth" },
                    "method": "POST",
                    "header": [
                      { "key": "Content-Type", "value": "application/json" }
                    ],
                    "body": {
                      "mode": "raw",
                      "raw": "{\"email\":\"qa@example.com\"}",
                      "options": { "raw": { "language": "json" } }
                    },
                    "url": {
                      "raw": "{{baseUrl}}/v1/login?remember=true",
                      "query": [
                        { "key": "remember", "value": "true" },
                        { "key": "debug", "value": "1", "disabled": true }
                      ]
                    }
                  }
                }
              ]
            },
            {
              "name": "List Orders",
              "request": {
                "method": "GET",
                "url": "{{baseUrl}}/v1/orders?status=open"
              }
            }
          ]
        }
        """#

        let imported = try APIFormatCodec.importData(Data(postmanJSON.utf8), fileName: "orders.postman_collection.json")
        XCTAssertEqual(imported.detectedFormat, .postmanV21)
        XCTAssertEqual(imported.collections.count, 1)

        let col = imported.collections[0]
        XCTAssertEqual(col.name, "Orders API")
        XCTAssertEqual(col.auth.kind, .bearer)
        XCTAssertEqual(col.auth.bearerToken, "{{authToken}}")
        XCTAssertEqual(col.variables.first?.key, "baseUrl")
        XCTAssertEqual(col.folders.count, 1)
        XCTAssertEqual(col.requests.count, 1)

        let loginReq = try XCTUnwrap(col.folders.first?.requests.first)
        XCTAssertEqual(loginReq.name, "Login")
        XCTAssertEqual(loginReq.method, .post)
        XCTAssertEqual(loginReq.auth.kind, .none)
        XCTAssertEqual(loginReq.url, "{{baseUrl}}/v1/login")
        XCTAssertEqual(loginReq.queryParams.count, 2)
        XCTAssertTrue(loginReq.queryParams[0].isEnabled)
        XCTAssertFalse(loginReq.queryParams[1].isEnabled)
        XCTAssertEqual(loginReq.body.mode, .json)
        XCTAssertTrue(loginReq.assertions.contains(where: { $0.target == .statusCode && $0.expectedValue == "200" }))
        XCTAssertTrue(loginReq.assertions.contains(where: { $0.target == .responseTimeMs && $0.expectedValue == "800" }))
        XCTAssertTrue(loginReq.extractors.contains(where: { $0.targetVariableName == "authToken" && $0.expression == "$.data.token" }))

        // Verify auth inheritance on root request
        let listCtx = try XCTUnwrap(col.request(withID: col.requests[0].id))
        XCTAssertEqual(listCtx.effectiveAuth.kind, .bearer)
        XCTAssertEqual(listCtx.effectiveAuth.bearerToken, "{{authToken}}")

        // Round-trip export -> re-import
        let exportedData = try APIFormatCodec.exportPostmanCollectionV21(col)
        let reimported = try APIFormatCodec.importData(exportedData, fileName: "exported.postman_collection.json")
        XCTAssertEqual(reimported.detectedFormat, .postmanV21)
        XCTAssertEqual(reimported.collections.first?.name, "Orders API")
        XCTAssertEqual(reimported.collections.first?.totalRequestCount, 2)
    }

    func testPostmanEnvironmentImportAndRedactedExport() throws {
        let envJSON = #"""
        {
          "id": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
          "name": "Staging",
          "_postman_variable_scope": "environment",
          "values": [
            { "key": "baseUrl", "value": "https://staging.example.com", "type": "default", "enabled": true },
            { "key": "apiSecret", "value": "super-secret-value-123", "type": "secret", "enabled": true },
            { "key": "disabledFlag", "value": "off", "enabled": false }
          ]
        }
        """#

        let imported = try APIFormatCodec.importData(Data(envJSON.utf8), fileName: "staging.postman_environment.json")
        XCTAssertEqual(imported.detectedFormat, .postmanV21)
        XCTAssertEqual(imported.environments.count, 1)

        let env = imported.environments[0]
        XCTAssertEqual(env.name, "Staging")
        XCTAssertEqual(env.variables.count, 3)
        XCTAssertEqual(env.variables[1].isSecret, true)
        XCTAssertEqual(env.variables[1].effectiveValue, "super-secret-value-123")
        XCTAssertEqual(env.variables[2].isEnabled, false)

        // Export with redactSecrets = true must NOT leak secret value!
        let redactedData = try APIFormatCodec.exportPostmanEnvironment(env, redactSecrets: true)
        let redactedText = String(data: redactedData, encoding: .utf8) ?? ""
        XCTAssertTrue(redactedText.contains("https://staging.example.com"))
        XCTAssertFalse(redactedText.contains("super-secret-value-123"))

        // Export to .env with redactSecrets = true must also strip secret
        let dotEnv = APIFormatCodec.exportDotEnv(env, redactSecrets: true)
        XCTAssertTrue(dotEnv.contains("baseUrl=https://staging.example.com"))
        XCTAssertFalse(dotEnv.contains("super-secret-value-123"))
    }

    // MARK: - 2. Insomnia v4 Import & Export

    func testInsomniaV4ImportNormalizesTemplatesAndExportsCleanly() throws {
        let insomniaJSON = #"""
        {
          "_type": "export",
          "__export_format": 4,
          "__export_source": "insomnia.desktop.app",
          "resources": [
            { "_id": "wrk_1", "_type": "workspace", "parentId": null, "name": "Insomnia Billing" },
            { "_id": "env_base", "_type": "environment", "parentId": "wrk_1", "name": "Base Environment", "data": { "baseUrl": "https://billing.local", "version": "v2" } },
            { "_id": "env_prod", "_type": "environment", "parentId": "env_base", "name": "Production", "data": { "baseUrl": "https://api.billing.io", "apiToken": "tok_live_999" } },
            { "_id": "fld_1", "_type": "request_group", "parentId": "wrk_1", "name": "Invoices", "metaSortKey": 1 },
            {
              "_id": "req_1",
              "_type": "request",
              "parentId": "fld_1",
              "name": "Create Invoice",
              "method": "POST",
              "url": "{{ _.baseUrl }}/{{ _.version }}/invoices",
              "headers": [{ "name": "Accept", "value": "application/json" }],
              "authentication": { "type": "bearer", "token": "{{ _.apiToken }}" },
              "body": { "mimeType": "application/json", "text": "{\"amount\":4200}" },
              "metaSortKey": 2
            }
          ]
        }
        """#

        let imported = try APIFormatCodec.importData(Data(insomniaJSON.utf8), fileName: "insomnia.json")
        XCTAssertEqual(imported.detectedFormat, .insomniaV4)
        XCTAssertEqual(imported.collections.count, 1)
        XCTAssertEqual(imported.environments.count, 2)

        let col = imported.collections[0]
        XCTAssertEqual(col.name, "Insomnia Billing")
        let req = try XCTUnwrap(col.folders.first?.requests.first)
        XCTAssertEqual(req.url, "{{baseUrl}}/{{version}}/invoices")
        XCTAssertEqual(req.auth.kind, .bearer)
        XCTAssertEqual(req.auth.bearerToken, "{{apiToken}}")
        XCTAssertEqual(req.body.mode, .json)

        let prodEnv = try XCTUnwrap(imported.environments.first(where: { $0.name == "Production" }))
        let vars = APIVariableResolver.mergedVariables(collection: col, environment: prodEnv)
        XCTAssertEqual(vars["baseUrl"], "https://api.billing.io")
        XCTAssertEqual(vars["version"], "v2")
        XCTAssertEqual(APIVariableResolver.resolve(req.url, variables: vars), "https://api.billing.io/v2/invoices")

        // Round-trip export back to Insomnia v4 with redacted secrets
        let exported = try APIFormatCodec.exportInsomniaV4(collection: col, environment: prodEnv, redactSecrets: true)
        let exportedStr = String(data: exported, encoding: .utf8) ?? ""
        XCTAssertFalse(exportedStr.contains("tok_live_999"))
        let reimported = try APIFormatCodec.importData(exported, fileName: "reexport_insomnia.json")
        XCTAssertEqual(reimported.detectedFormat, .insomniaV4)
        XCTAssertEqual(reimported.collections.first?.totalRequestCount, 1)
    }

    // MARK: - 3. OpenAPI 3.0, HAR 1.2, .http, and cURL Importers

    func testOpenAPIHARHTTPAndCurlImport() throws {
        // OpenAPI 3.0
        let openAPI = #"""
        {
          "openapi": "3.0.3",
          "info": { "title": "Petstore Mini", "version": "1.0.0" },
          "servers": [{ "url": "https://pets.example.com/api" }],
          "paths": {
            "/pets/{petId}": {
              "get": {
                "tags": ["Pets"],
                "summary": "Find pet by ID",
                "parameters": [{ "name": "expand", "in": "query", "example": "owner", "required": true }]
              },
              "post": {
                "tags": ["Pets"],
                "summary": "Update pet",
                "requestBody": {
                  "content": {
                    "application/json": {
                      "schema": { "type": "object", "properties": { "name": { "type": "string", "example": "Milo" } } }
                    }
                  }
                }
              }
            }
          }
        }
        """#
        let oai = try APIFormatCodec.importData(Data(openAPI.utf8), fileName: "petstore.json")
        XCTAssertEqual(oai.detectedFormat, .openAPI3)
        XCTAssertEqual(oai.collections.first?.name, "Petstore Mini")
        XCTAssertEqual(oai.collections.first?.totalRequestCount, 2)
        XCTAssertEqual(oai.collections.first?.folders.first?.name, "Pets")
        XCTAssertEqual(oai.collections.first?.folders.first?.requests.first?.url, "{{baseUrl}}/pets/{{petId}}")

        // HAR 1.2
        let har = #"""
        {
          "log": {
            "version": "1.2",
            "entries": [
              {
                "request": {
                  "method": "POST",
                  "url": "https://api.demo.test/v1/items?limit=10",
                  "headers": [{ "name": "Content-Type", "value": "application/json" }],
                  "postData": { "mimeType": "application/json", "text": "{\"sku\":\"A1\"}" }
                }
              }
            ]
          }
        }
        """#
        let harOut = try APIFormatCodec.importData(Data(har.utf8), fileName: "capture.har")
        XCTAssertEqual(harOut.detectedFormat, .har)
        XCTAssertEqual(harOut.collections.first?.requests.first?.method, .post)
        XCTAssertEqual(harOut.collections.first?.requests.first?.queryParams.first?.key, "limit")

        // .http file + export round-trip
        let httpText = """
        @host = https://httpbin.org

        ### Check Status
        GET {{host}}/get?source=ceptra
        Accept: application/json

        ### Post Payload
        POST {{host}}/post
        Content-Type: application/json

        {"hello": "world"}
        """
        let httpOut = try APIFormatCodec.importData(Data(httpText.utf8), fileName: "smoke.http")
        XCTAssertEqual(httpOut.detectedFormat, .httpFile)
        XCTAssertEqual(httpOut.collections.first?.totalRequestCount, 2)
        XCTAssertEqual(httpOut.collections.first?.variables.first?.key, "host")
        let exportedHTTP = APIFormatCodec.exportHTTPFile(try XCTUnwrap(httpOut.collections.first))
        XCTAssertTrue(exportedHTTP.contains("### Check Status"))
        XCTAssertTrue(exportedHTTP.contains("POST {{host}}/post"))

        // cURL command
        let curlCmd = """
        curl -X POST 'https://api.example.com/v1/tokens?scope=read' \\
          -H 'Authorization: Bearer secret_tok' \\
          -H 'Content-Type: application/json' \\
          --data-raw '{"grant":"client_credentials"}'
        """
        let curlOut = try APIFormatCodec.importData(Data(curlCmd.utf8))
        XCTAssertEqual(curlOut.detectedFormat, .curl)
        let curlReq = try XCTUnwrap(curlOut.collections.first?.requests.first)
        XCTAssertEqual(curlReq.method, .post)
        XCTAssertEqual(curlReq.url, "https://api.example.com/v1/tokens")
        XCTAssertEqual(curlReq.queryParams.first?.key, "scope")
        XCTAssertEqual(curlReq.auth.kind, .bearer)
        XCTAssertEqual(curlReq.auth.bearerToken, "secret_tok")
        XCTAssertEqual(curlReq.body.mode, .json)
    }

    // MARK: - 4. Variable Resolution, JSONPath, CodeGen & Persistence

    func testVariableResolutionJSONPathCodeGenerationAndStore() throws {
        let col = APICollection(name: "Shop", variables: [
            APIKeyValueItem(key: "baseUrl", value: "https://col.example.com"),
            APIKeyValueItem(key: "onlyCol", value: "from-col")
        ])
        let env = APIEnvironment(name: "QA", variables: [
            APIEnvironmentVariable(key: "baseUrl", initialValue: "https://qa.example.com"),
            APIEnvironmentVariable(key: "token", initialValue: "init", currentValue: "local-override", isSecret: true)
        ])
        let merged = APIVariableResolver.mergedVariables(collection: col, environment: env, runtimeOverrides: ["runtimeId": "42"])
        XCTAssertEqual(merged["baseUrl"], "https://qa.example.com")
        XCTAssertEqual(merged["onlyCol"], "from-col")
        XCTAssertEqual(merged["token"], "local-override")
        XCTAssertEqual(merged["runtimeId"], "42")

        let resolved = APIVariableResolver.resolve("{{baseUrl}}/items/{{runtimeId}}?req={{$guid}}&missing={{nope}}", variables: merged)
        XCTAssertTrue(resolved.hasPrefix("https://qa.example.com/items/42?req="))
        XCTAssertFalse(resolved.contains("{{$guid}}"))
        XCTAssertEqual(APIVariableResolver.unresolvedVariableNames(in: "{{baseUrl}}/{{nope}}", variables: merged), ["nope"])

        // JSONPath
        let json = #"{"data":{"users":[{"id":7,"name":"Ada"},{"id":8,"name":"Grace"}]},"ok":true}"#
        XCTAssertEqual(APIVariableResolver.evaluateJSONPath("$.data.users[0].name", inJSONString: json), "Ada")
        XCTAssertEqual(APIVariableResolver.evaluateJSONPath("$.data.users[1].id", inJSONString: json), "8")
        XCTAssertEqual(APIVariableResolver.evaluateJSONPath("$.data.users.length", inJSONString: json), "2")
        XCTAssertEqual(APIVariableResolver.evaluateJSONPath("$.ok", inJSONString: json), "true")
        XCTAssertNil(APIVariableResolver.evaluateJSONPath("$.data.missing", inJSONString: json))

        // Code generation across all 4 languages + full test suite file
        let sample = APIStudioStore.makeStarterSample()
        let firstReq = try XCTUnwrap(sample.collection.flattenedRequests().first)
        let vars = APIVariableResolver.mergedVariables(collection: sample.collection, environment: sample.environment)
        XCTAssertTrue(APICodeGenerator.snippet(for: firstReq.request, effectiveAuth: firstReq.effectiveAuth, variables: vars, language: .curl).contains("curl -X GET"))
        XCTAssertTrue(APICodeGenerator.snippet(for: firstReq.request, effectiveAuth: firstReq.effectiveAuth, variables: vars, language: .codeceptJS).contains("I.sendGetRequest"))
        XCTAssertTrue(APICodeGenerator.snippet(for: firstReq.request, effectiveAuth: firstReq.effectiveAuth, variables: vars, language: .playwrightTS).contains("request.get"))
        XCTAssertTrue(APICodeGenerator.snippet(for: firstReq.request, effectiveAuth: firstReq.effectiveAuth, variables: vars, language: .playwrightPython).contains("api_request_context.get"))

        let pySuite = APICodeGenerator.generateTestFile(for: sample.collection, environment: sample.environment, framework: .playwrightPython)
        XCTAssertTrue(pySuite.suggestedFileName.hasSuffix(".py"))
        XCTAssertTrue(pySuite.content.contains("def test_get_todo_by_id"))

        // Workspace persistence store round-trip
        let root = try makeTempDir("api-store")
        let store = APIStudioStore()
        let dataToSave = APIStudioWorkspaceData(collections: [sample.collection], environments: [sample.environment], activeEnvironmentID: sample.environment.id)
        store.save(dataToSave, workspaceRoot: root)
        let loaded = store.load(workspaceRoot: root)
        XCTAssertEqual(loaded.collections.count, 1)
        XCTAssertEqual(loaded.environments.count, 1)
        XCTAssertEqual(loaded.activeEnvironmentID, sample.environment.id)
    }

    // MARK: - 5. Live Localhost Collection Run with Variable Chaining & Replay HTML Generation

    func testLiveCollectionRunnerExecutesChainedRequestsAssertionsAndReplayHTML() async throws {
        let pythonExec = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: pythonExec) else {
            throw XCTSkip("python3 not installed on host")
        }

        // Launch an ephemeral local HTTP server on 127.0.0.1:0 with /login and /me endpoints
        let serverScript = #"""
        import http.server, json, sys
        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args): pass
            def do_POST(self):
                length = int(self.headers.get("Content-Length", "0"))
                raw = self.rfile.read(length).decode("utf-8") if length else "{}"
                body = json.dumps({"token": "chained-jwt-xyz", "received": json.loads(raw)}).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Set-Cookie", "sid=abc123; Path=/; HttpOnly")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            def do_GET(self):
                auth = self.headers.get("Authorization", "")
                ok = (auth == "Bearer chained-jwt-xyz")
                body = json.dumps({"user": "qa-bot", "authorized": ok}).encode("utf-8")
                self.send_response(200 if ok else 401)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        srv = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        print(srv.server_address[1], flush=True)
        srv.serve_forever()
        """#

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonExec)
        proc.arguments = ["-u", "-c", serverScript]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        try proc.run()
        defer { proc.terminate() }

        // Read assigned port line
        var portBuf = Data()
        while true {
            let chunk = outPipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            portBuf.append(chunk)
            if portBuf.contains(10) { break }
        }
        let portStr = (String(data: portBuf, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let port = try XCTUnwrap(Int(portStr), "Failed to start local test server")

        let env = APIEnvironment(name: "Localhost", variables: [
            APIEnvironmentVariable(key: "baseUrl", initialValue: "http://127.0.0.1:\(port)")
        ])

        let loginReq = APIRequestItem(
            name: "Login",
            method: .post,
            url: "{{baseUrl}}/login",
            headers: [APIKeyValueItem(key: "Content-Type", value: "application/json")],
            auth: .none,
            body: APIBodyConfig(mode: .json, rawText: #"{"user":"qa-bot"}"#),
            assertions: [
                APIAssertionRule(name: "Login 200", target: .statusCode, op: .equals, expectedValue: "200"),
                APIAssertionRule(name: "Token returned", target: .jsonPath, property: "$.token", op: .equals, expectedValue: "chained-jwt-xyz")
            ],
            extractors: [
                APIVariableExtractor(source: .jsonPath, expression: "$.token", targetVariableName: "authToken", scope: .environment)
            ]
        )

        let profileReq = APIRequestItem(
            name: "Get Profile",
            method: .get,
            url: "{{baseUrl}}/me",
            auth: .inherit,
            assertions: [
                APIAssertionRule(name: "Authorized 200", target: .statusCode, op: .equals, expectedValue: "200"),
                APIAssertionRule(name: "User matches", target: .jsonPath, property: "$.user", op: .equals, expectedValue: "qa-bot")
            ]
        )

        let col = APICollection(
            name: "Chained Auth Flow",
            auth: APIAuthConfig(kind: .bearer, bearerToken: "{{authToken}}"),
            requests: [loginReq, profileReq]
        )

        let run = await APIRequestRunner.runCollection(col, environment: env)
        XCTAssertEqual(run.summary.results.count, 2)
        XCTAssertEqual(run.summary.passedCount, 2)
        XCTAssertEqual(run.summary.failedCount, 0)
        XCTAssertEqual(run.environmentUpdates["authToken"], "chained-jwt-xyz")
        XCTAssertEqual(run.summary.results[0].cookies.first?.name, "sid")
        XCTAssertEqual(run.summary.results[1].statusCode, 200)

        // Verify conversion to TimeTravelHTMLReportBuilder redacts Bearer token and sets API mode!
        let (report, bundle) = run.summary.toTimeTravelReport(projectPath: "/tmp", projectName: "Demo")
        let html = TimeTravelHTMLReportBuilder.build(report, traceBundle: bundle)
        XCTAssertTrue(html.contains("\"reportMode\":\"api\""))
        XCTAssertTrue(html.contains("Get Profile"))
        XCTAssertFalse(html.contains("Bearer chained-jwt-xyz"))
    }

    // MARK: - 6. Curated Example Templates & Sample Multi-Format Files on Disk

    func testExampleTemplatesAndGeneratedSampleFilesReimportCleanlyAcrossAllFormats() throws {
        // 1. Every built-in example template has runnable requests, assertions & environment variables
        for template in APIStudioStore.ExampleTemplate.allCases {
            let ex = APIStudioStore.makeExample(template)
            XCTAssertGreaterThanOrEqual(ex.collection.totalRequestCount, 2, "Template \(template) should have multiple requests")
            XCTAssertFalse(ex.environments.isEmpty)
            let merged = APIVariableResolver.mergedVariables(collection: ex.collection, environment: ex.environments.first)
            for entry in ex.collection.flattenedRequests() {
                let resolved = APIVariableResolver.resolve(entry.request.url, variables: merged)
                XCTAssertTrue(resolved.hasPrefix("https://"), "Expected resolved HTTPS URL for \(entry.request.name), got \(resolved)")
                XCTAssertFalse(entry.request.assertions.isEmpty)
            }
        }

        // 2. Generate all 6 sample import files on disk and verify every single one re-imports with the exact right format
        let outDir = try makeTempDir("api-examples")
        let files = try APIStudioStore.createSampleImportFiles(at: outDir)
        XCTAssertEqual(files.count, 6)

        let expectedFormatsByFile: [String: (format: APISourceFormat, minCollections: Int, minEnvs: Int)] = [
            "jsonplaceholder.postman_collection.json": (.postmanV21, 1, 0),
            "jsonplaceholder.postman_environment.json": (.postmanV21, 0, 1),
            "httpbin-auth.insomnia_v4.json": (.insomniaV4, 1, 1),
            "jsonplaceholder.openapi.json": (.openAPI3, 1, 0),
            "quick-checks.http": (.httpFile, 1, 0),
            "demo.env": (.ceptra, 0, 1)
        ]

        for fileURL in files {
            let spec = try XCTUnwrap(expectedFormatsByFile[fileURL.lastPathComponent], "Unexpected file \(fileURL.lastPathComponent)")
            let data = try Data(contentsOf: fileURL)
            let outcome = try APIFormatCodec.importData(data, fileName: fileURL.lastPathComponent)
            XCTAssertEqual(outcome.detectedFormat, spec.format, "Wrong detected format for \(fileURL.lastPathComponent)")
            XCTAssertGreaterThanOrEqual(outcome.collections.count, spec.minCollections, "Missing collections in \(fileURL.lastPathComponent)")
            XCTAssertGreaterThanOrEqual(outcome.environments.count, spec.minEnvs, "Missing environments in \(fileURL.lastPathComponent)")
        }
    }

    // MARK: - 7. Collection & Folder Scripts, Pinned Env, Recursive Tree Helpers & Legacy Decoding

    func testCollectionAndFolderScriptsPinnedEnvAndLegacyDecoding() throws {
        // 1. Legacy studio JSON without pinnedEnvironmentID or collection/folder scripts decodes safely
        let legacyJSON = #"""
        {
          "version": 1,
          "collections": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "name": "Legacy Collection",
              "description": "Old format",
              "sourceFormat": "ceptra",
              "auth": { "kind": "none", "bearerToken": "", "basicUsername": "", "basicPassword": "", "apiKeyName": "X-API-Key", "apiKeyValue": "", "apiKeyIn": "header" },
              "variables": [],
              "folders": [
                {
                  "id": "22222222-2222-2222-2222-222222222222",
                  "name": "Legacy Folder",
                  "description": "",
                  "auth": { "kind": "inherit", "bearerToken": "", "basicUsername": "", "basicPassword": "", "apiKeyName": "X-API-Key", "apiKeyValue": "", "apiKeyIn": "header" },
                  "folders": [],
                  "requests": []
                }
              ],
              "requests": [],
              "createdAt": "2026-01-01T00:00:00Z",
              "updatedAt": "2026-01-01T00:00:00Z"
            }
          ],
          "environments": []
        }
        """#
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let decoded = try dec.decode(APIStudioWorkspaceData.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.collections.count, 1)
        XCTAssertNil(decoded.collections[0].pinnedEnvironmentID)
        XCTAssertEqual(decoded.collections[0].preRequestScript, "")
        XCTAssertEqual(decoded.collections[0].postResponseScript, "")
        XCTAssertEqual(decoded.collections[0].folders[0].preRequestScript, "")

        // 2. Recursive allFolderIDs, updateFolder, inheritedAuthContext & ancestorScripts
        let deepReq = APIRequestItem(name: "Deep Endpoint", method: .get, url: "{{baseUrl}}/deep", auth: .inherit)
        let childFolder = APIFolder(
            name: "Child",
            auth: .inherit,
            preRequestScript: "// child pre",
            postResponseScript: "pm.test('Child 200', () => pm.response.to.have.status(200));",
            requests: [deepReq]
        )
        let parentFolder = APIFolder(
            name: "Parent",
            auth: APIAuthConfig(kind: .apiKey, apiKeyName: "X-Folder-Key", apiKeyValue: "{{folderKey}}"),
            preRequestScript: "// parent pre",
            postResponseScript: "// parent post",
            folders: [childFolder]
        )
        let pinnedEnv = APIEnvironment(name: "Staging", variables: [
            APIEnvironmentVariable(key: "baseUrl", initialValue: "https://staging.example.com")
        ])
        var col = APICollection(
            name: "Root API",
            auth: APIAuthConfig(kind: .bearer, bearerToken: "{{rootToken}}"),
            preRequestScript: "// root pre",
            postResponseScript: "// root post",
            pinnedEnvironmentID: pinnedEnv.id,
            folders: [parentFolder]
        )

        XCTAssertEqual(Set(col.allFolderIDs()), Set([parentFolder.id, childFolder.id]))
        XCTAssertEqual(col.ancestorPath(forFolderID: childFolder.id), ["Root API", "Parent", "Child"])

        let inheritedForChild = try XCTUnwrap(col.inheritedAuthContext(forFolderID: childFolder.id))
        XCTAssertEqual(inheritedForChild.auth.kind, .apiKey)
        XCTAssertTrue(inheritedForChild.sourceName.contains("Parent"))

        let inheritedForParent = try XCTUnwrap(col.inheritedAuthContext(forFolderID: parentFolder.id))
        XCTAssertEqual(inheritedForParent.auth.kind, .bearer)
        XCTAssertTrue(inheritedForParent.sourceName.contains("Root API"))

        let scripts = col.ancestorScripts(forRequestID: deepReq.id)
        XCTAssertEqual(scripts.preScripts, ["// root pre", "// parent pre", "// child pre"])
        XCTAssertEqual(scripts.postScripts.count, 3)

        // Update folder metadata/scripts without losing child requests
        var editedChild = childFolder
        editedChild.name = "Renamed Child"
        editedChild.description = "Updated docs"
        XCTAssertTrue(col.updateFolder(editedChild))
        XCTAssertEqual(col.folder(withID: childFolder.id)?.name, "Renamed Child")
        XCTAssertEqual(col.folder(withID: childFolder.id)?.requests.count, 1)

        // 3. Postman v2.1 round-trip preserves collection & folder events (pre-request + test scripts)
        let exported = try APIFormatCodec.exportPostmanCollectionV21(col)
        let reimported = try APIFormatCodec.importData(exported, fileName: "roundtrip.postman_collection.json")
        let roundCol = try XCTUnwrap(reimported.collections.first)
        XCTAssertEqual(roundCol.preRequestScript, "// root pre")
        XCTAssertEqual(roundCol.postResponseScript, "// root post")
        XCTAssertEqual(roundCol.folders.first?.preRequestScript, "// parent pre")
        XCTAssertEqual(roundCol.folders.first?.folders.first?.preRequestScript, "// child pre")

        // 4. Pinned environment ID persists cleanly in APIStudioStore
        let storeDir = try makeTempDir("api-pin-store")
        let store = APIStudioStore()
        store.save(APIStudioWorkspaceData(collections: [col], environments: [pinnedEnv], activeEnvironmentID: nil), workspaceRoot: storeDir)
        let reloaded = store.load(workspaceRoot: storeDir)
        XCTAssertEqual(reloaded.collections.first?.pinnedEnvironmentID, pinnedEnv.id)
    }

    // MARK: - 8. Resolved Variable Inspection, Shadowing & Source Attribution

    func testVariableInspectionTracksSourcesPrecedenceSecretsAndUnresolved() throws {
        let col = APICollection(
            name: "Payments",
            variables: [
                APIKeyValueItem(key: "baseUrl", value: "https://col-default.example.com"),
                APIKeyValueItem(key: "tenant", value: "acme")
            ]
        )
        let env = APIEnvironment(
            name: "Staging",
            variables: [
                APIEnvironmentVariable(key: "baseUrl", initialValue: "https://staging.example.com"),
                APIEnvironmentVariable(key: "apiToken", initialValue: "", currentValue: "secret-123", isSecret: true)
            ]
        )
        let req = APIRequestItem(
            name: "Charge",
            method: .post,
            url: "{{baseUrl}}/v1/{{tenant}}/charges",
            headers: [APIKeyValueItem(key: "X-Correlation", value: "{{$guid}}")],
            auth: APIAuthConfig(kind: .bearer, bearerToken: "{{apiToken}}"),
            body: APIBodyConfig(mode: .json, rawText: #"{"customer":"{{missingCustomer}}"}"#)
        )

        let referenced = APIVariableResolver.referencedVariableNames(in: req, effectiveAuth: req.auth)
        XCTAssertEqual(referenced, ["baseUrl", "tenant", "$guid", "apiToken", "missingCustomer"])

        let inspected = APIVariableResolver.inspectVariables(
            collection: col,
            environment: env,
            isPinnedEnvironment: true,
            request: req,
            effectiveAuth: req.auth
        )

        // Unresolved variable is surfaced first
        XCTAssertEqual(inspected.first?.key, "missingCustomer")
        XCTAssertEqual(inspected.first?.source, .unresolved)
        XCTAssertEqual(inspected.first?.isReferencedInRequest, true)

        // baseUrl comes from Pinned Staging env and records shadowed collection source
        let baseVar = try XCTUnwrap(inspected.first(where: { $0.key == "baseUrl" }))
        XCTAssertEqual(baseVar.resolvedValue, "https://staging.example.com")
        XCTAssertEqual(baseVar.source, .environment(id: env.id, name: "Staging", isPinned: true))
        XCTAssertEqual(baseVar.shadowedSources, [.collection(id: col.id, name: "Payments")])

        // Secret flag preserved on apiToken
        let tokenVar = try XCTUnwrap(inspected.first(where: { $0.key == "apiToken" }))
        XCTAssertTrue(tokenVar.isSecret)
        XCTAssertEqual(tokenVar.resolvedValue, "secret-123")

        // Dynamic $guid previewed cleanly
        let guidVar = try XCTUnwrap(inspected.first(where: { $0.key == "$guid" }))
        XCTAssertEqual(guidVar.source, .dynamicBuiltin)
        XCTAssertFalse(guidVar.resolvedValue.isEmpty)
    }

    // MARK: - 9. Code Beautifier & Syntax Tokenization for Snippets & Payloads

    func testCodeFormatterAndSyntaxTokenizerForJSONGraphQLJSXMLAndCurl() throws {
        // Template-safe JSON beautify, validate & minify with unquoted {{var}}
        let messyJSON = #"{"id":{{todoId}},"title":"Hello {{user}}","active":true}"#
        XCTAssertNil(APICodeFormatter.validateJSON(messyJSON))
        let prettyJSON = APICodeFormatter.beautify(messyJSON, language: .json)
        XCTAssertTrue(prettyJSON.contains("\n"))
        XCTAssertTrue(prettyJSON.contains("\"id\" : {{todoId}}") || prettyJSON.contains("\"id\": {{todoId}}"))
        XCTAssertTrue(prettyJSON.contains("Hello {{user}}"))

        let minified = APICodeFormatter.minifyJSON(prettyJSON)
        XCTAssertFalse(minified.contains("\n"))
        XCTAssertTrue(minified.contains("{{todoId}}"))
        XCTAssertNotNil(APICodeFormatter.validateJSON("{invalid json"))

        // GraphQL beautify
        let messyGQL = "query GetCountry($code:ID!){country(code:$code){name emoji capital}}"
        let prettyGQL = APICodeFormatter.beautify(messyGQL, language: .graphql)
        XCTAssertTrue(prettyGQL.contains("query GetCountry($code: ID!) {"))
        XCTAssertTrue(prettyGQL.contains("  country(code: $code) {"))
        XCTAssertTrue(prettyGQL.contains("    name"))
        XCTAssertTrue(prettyGQL.contains("    emoji"))

        // JavaScript beautify
        let messyJS = "pm.test('ok', () => { const data = pm.response.json(); pm.environment.set('id', data.id); });"
        let prettyJS = APICodeFormatter.beautify(messyJS, language: .javascript)
        XCTAssertTrue(prettyJS.contains("\n"))
        XCTAssertTrue(prettyJS.contains("  const data = pm.response.json();"))

        // XML beautify
        let messyXML = "<root><item id=\"1\"><name>Widget</name></item></root>"
        let prettyXML = APICodeFormatter.beautify(messyXML, language: .xml)
        XCTAssertTrue(prettyXML.contains("\n  <item id=\"1\">"))

        // cURL beautify
        let singleCurl = "curl -X POST 'https://api.example.com/items' -H 'Accept: application/json' -H 'Authorization: Bearer tok' -d '{\"a\":1}'"
        let prettyCurl = APICodeFormatter.beautify(singleCurl, language: .curl)
        XCTAssertTrue(prettyCurl.contains("\\\n"))
        XCTAssertTrue(prettyCurl.contains("  -H 'Accept: application/json'"))

        // Syntax tokenizer spans for graphql, curl, and json
        let gqlSpans = CodeSnapshotEngine.tokenize(code: prettyGQL, language: "graphql")
        XCTAssertTrue(gqlSpans.contains(where: { $0.kind == .keyword }))
        XCTAssertTrue(gqlSpans.contains(where: { $0.kind == .actor }))

        let curlSpans = CodeSnapshotEngine.tokenize(code: prettyCurl, language: "curl")
        XCTAssertTrue(curlSpans.contains(where: { $0.kind == .dsl }))
        XCTAssertTrue(curlSpans.contains(where: { $0.kind == .keyword }))

        let jsonSpans = CodeSnapshotEngine.tokenize(code: prettyJSON, language: "json")
        XCTAssertTrue(jsonSpans.contains(where: { $0.kind == .property }))
        XCTAssertTrue(jsonSpans.contains(where: { $0.kind == .string }))
    }

    // MARK: - 10. JavaScriptCore Postman `pm.*` Runtime (Pre-request, Post-response, Chai `pm.expect`, CryptoJS, Console)

    func testPostmanScriptRuntimeSupportsPMAPIsChaiExpectCryptoJSAndErrorCapture() async throws {
        let reqID = UUID()
        let respSnap = APIScriptResponseSnapshot(
            statusCode: 200,
            statusText: "OK",
            headers: [APIKeyValueItem(key: "Content-Type", value: "application/json; charset=utf-8")],
            cookies: [APICookieItem(name: "session", value: "xyz")],
            body: #"{"id":42,"user":{"name":"Ada","roles":["admin","qa"]},"active":true}"#,
            responseTimeMs: 120,
            responseSizeBytes: 69
        )

        let script = #"""
        console.log('Checking response for', pm.info.requestName);
        const body = pm.response.json();

        pm.test('Status & headers valid', () => {
          pm.response.to.have.status(200);
          pm.response.to.be.ok;
          pm.response.to.be.json;
          pm.response.to.have.header('content-type', 'application/json');
          pm.response.to.have.jsonBody('user.name', 'Ada');
        });

        pm.test('Chai pm.expect assertions', () => {
          pm.expect(body.id).to.equal(42);
          pm.expect(body.user.name).to.be.a('string').and.include('Ad');
          pm.expect(body.user.roles).to.be.an('array').and.have.lengthOf(2);
          pm.expect(body.user.roles).to.have.lengthOf.above(1);
          pm.expect(body).to.have.nested.property('user.name', 'Ada');
          pm.expect(body.user).to.include.keys('name', 'roles');
          pm.expect(pm.response.responseTime).to.be.below(500);
          pm.expect(pm.response.code).to.be.oneOf([200, 201]);
          pm.expect(body.active).to.be.true;
          pm.expect(body.missing).to.be.undefined;
        });

        pm.test('Intentional failure reports message', () => {
          pm.expect(body.id).to.equal(999);
        });

        // Variables, Base64, CryptoJS HMAC, template replaceIn & legacy globals
        pm.environment.set('extractedUserId', body.id);
        pm.environment.unset('staleKey');
        pm.collectionVariables.set('b64User', btoa(body.user.name));
        pm.collectionVariables.set('decodedUser', atob(btoa(body.user.name)));
        const sig = CryptoJS.HmacSHA256('hello', 'secret').toString(CryptoJS.enc.Hex);
        pm.environment.set('hmacSig', sig);
        pm.environment.set('resolvedTpl', pm.variables.replaceIn('{{baseUrl}}/users/{{extractedUserId}}'));
        tests['Legacy test syntax passes'] = responseCode.code === 200;
        """#

        let ctx = APIScriptExecutionContext(
            phase: .postResponse,
            requestID: reqID,
            requestName: "Get User",
            method: "GET",
            url: "https://api.example.com/users/42",
            headers: ["Accept": "application/json"],
            bodyMode: "none",
            rawBody: "",
            authType: "none",
            environmentVariables: ["baseUrl": "https://api.example.com", "staleKey": "old"],
            collectionVariables: ["colVar": "v1"],
            response: respSnap
        )

        let outcome = await APIScriptRuntime.run(
            scripts: [APIScriptUnit(sourceLabel: "Request: Get User (Post-response)", code: script)],
            context: ctx
        )

        XCTAssertEqual(outcome.assertions.count, 4)
        XCTAssertEqual(outcome.assertions[0].title, "Status & headers valid")
        XCTAssertTrue(outcome.assertions[0].passed)
        XCTAssertEqual(outcome.assertions[1].title, "Chai pm.expect assertions")
        XCTAssertTrue(outcome.assertions[1].passed)
        XCTAssertEqual(outcome.assertions[2].title, "Intentional failure reports message")
        XCTAssertFalse(outcome.assertions[2].passed)
        XCTAssertTrue(outcome.assertions[2].message?.contains("999") == true)
        XCTAssertEqual(outcome.assertions[3].title, "Legacy test syntax passes")
        XCTAssertTrue(outcome.assertions[3].passed)

        XCTAssertEqual(outcome.environmentUpdates["extractedUserId"], "42")
        XCTAssertEqual(outcome.environmentUnsets, ["staleKey"])
        XCTAssertEqual(outcome.collectionUpdates["b64User"], "QWRh")
        XCTAssertEqual(outcome.collectionUpdates["decodedUser"], "Ada")
        XCTAssertEqual(outcome.environmentUpdates["hmacSig"], "88aab3ede8d3adf94d26ab90d3bafd4a2083070c3bcce9c014ee04a443847c0b")
        XCTAssertEqual(outcome.environmentUpdates["resolvedTpl"], "https://api.example.com/users/42")
        XCTAssertTrue(outcome.logs.contains(where: { $0.message.contains("Checking response for Get User") }))

        // Syntax/runtime error is safely captured without crashing
        let broken = await APIScriptRuntime.run(
            scripts: [APIScriptUnit(sourceLabel: "Broken Script", code: "nonExistentSymbol.boom();")],
            context: ctx
        )
        XCTAssertTrue(broken.logs.contains(where: { $0.level == .error && $0.message.contains("nonExistentSymbol") }))
        XCTAssertTrue(broken.assertions.contains(where: { !$0.passed && $0.title.contains("Broken Script") }))

        // Extended Postman sandbox namespaces: pm.iterationData, pm.cookies, pm.request.url.query, Buffer, lodash, moment, querystring, pm.visualizer
        let extendedScript = #"""
        const _ = require('lodash');
        const moment = require('moment');
        const qs = require('querystring');

        const missingIter = pm.iterationData.get('nonexistent');
        const presentIter = pm.iterationData.get('rowKey');
        pm.request.url.query.upsert({ key: 'page', value: '2' });
        pm.visualizer.set('<div>{{name}}</div>', { name: 'Ada' });

        pm.test('Extended Postman namespaces work cleanly', () => {
          pm.expect(missingIter).to.be.undefined;
          pm.expect(presentIter).to.equal('rowVal');
          pm.expect(pm.variables.get('rowKey')).to.equal('rowVal');
          pm.expect(pm.info.iteration).to.equal(0);
          pm.expect(pm.cookies.get('session')).to.equal('xyz');
          pm.expect(pm.response.reason()).to.equal('OK');
          pm.expect(pm.response.size().body).to.equal(69);
          pm.expect(Buffer.from('hello', 'utf8').toString('base64')).to.equal('aGVsbG8=');
          pm.expect(_.get({ a: { b: 7 } }, 'a.b')).to.equal(7);
          pm.expect(moment('2026-06-15T00:00:00Z').utc().format('YYYY-MM-DD')).to.equal('2026-06-15');
          pm.expect(qs.stringify({ a: '1', b: 'two' })).to.equal('a=1&b=two');
        });
        """#

        let extCtx = APIScriptExecutionContext(
            phase: .postResponse,
            requestID: reqID,
            requestName: "Extended Sandbox",
            method: "GET",
            url: "https://api.example.com/items?limit=10",
            headers: [:],
            bodyMode: "none",
            rawBody: "",
            authType: "none",
            environmentVariables: [:],
            collectionVariables: [:],
            iterationData: ["rowKey": "rowVal"],
            response: respSnap
        )
        let extOut = await APIScriptRuntime.run(
            scripts: [APIScriptUnit(sourceLabel: "Extended", code: extendedScript)],
            context: extCtx
        )
        XCTAssertEqual(extOut.assertions.count, 1)
        XCTAssertTrue(extOut.assertions[0].passed, "Extended assertions failed: \(extOut.assertions[0].message ?? "")")
        XCTAssertEqual(extOut.mutatedURL, "https://api.example.com/items?limit=10&page=2")
    }

    func testLiveLocalhostPreRequestAndPostResponsePMScriptsWithSendRequestAndChaining() async throws {
        let pythonExec = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: pythonExec) else {
            throw XCTSkip("python3 not installed on host")
        }

        let serverScript = #"""
        import http.server, json
        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args): pass
            def do_POST(self):
                if self.path == "/token":
                    body = json.dumps({"access_token": "live-pm-token-999"}).encode("utf-8")
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                    return
                self.send_response(404)
                self.end_headers()
            def do_GET(self):
                auth = self.headers.get("Authorization", "")
                sig = self.headers.get("X-Signature", "")
                trace = self.headers.get("X-Trace", "")
                payload = {
                    "path": self.path,
                    "auth": auth,
                    "sig": sig,
                    "trace": trace,
                    "nextItem": "item-777"
                }
                body = json.dumps(payload).encode("utf-8")
                self.send_response(200 if auth == "Bearer live-pm-token-999" else 401)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        srv = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        print(srv.server_address[1], flush=True)
        srv.serve_forever()
        """#

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonExec)
        proc.arguments = ["-u", "-c", serverScript]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        try proc.run()
        defer { proc.terminate() }

        var portBuf = Data()
        while true {
            let chunk = outPipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            portBuf.append(chunk)
            if portBuf.contains(10) { break }
        }
        let port = try XCTUnwrap(Int((String(data: portBuf, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))

        let env = APIEnvironment(name: "Local", variables: [
            APIEnvironmentVariable(key: "baseUrl", initialValue: "http://127.0.0.1:\(port)")
        ])

        // Root collection pre-request fetches token via `pm.sendRequest` and signs with CryptoJS
        let colPreScript = #"""
        if (!pm.environment.get('apiToken')) {
          pm.sendRequest({
            url: pm.variables.replaceIn('{{baseUrl}}/token'),
            method: 'POST'
          }, (err, res) => {
            if (!err && res.code === 200) {
              pm.environment.set('apiToken', res.json().access_token);
            }
          });
        }
        const sig = CryptoJS.SHA256('ceptra-signed').toString(CryptoJS.enc.Hex);
        pm.request.headers.upsert({ key: 'X-Signature', value: sig });
        """#

        let folderPostScript = #"""
        pm.test('Folder invariant: 200 OK', () => {
          pm.response.to.have.status(200);
        });
        """#

        let req1 = APIRequestItem(
            name: "First Request",
            method: .get,
            url: "{{baseUrl}}/first",
            auth: .inherit,
            preRequestScript: #"""
            pm.collectionVariables.set('traceId', 'trace-42');
            pm.request.headers.upsert({ key: 'X-Trace', value: '{{traceId}}' });
            console.log('Pre-request trace set');
            """#,
            postResponseScript: #"""
            const data = pm.response.json();
            pm.test('Echoed pre-request headers & token', () => {
              pm.expect(data.auth).to.equal('Bearer live-pm-token-999');
              pm.expect(data.trace).to.equal('trace-42');
              pm.expect(data.sig).to.be.a('string').and.have.lengthOf(64);
            });
            pm.environment.set('chainedItem', data.nextItem);
            """#
        )

        let req2 = APIRequestItem(
            name: "Chained Request",
            method: .get,
            url: "{{baseUrl}}/items/{{chainedItem}}",
            auth: .inherit,
            postResponseScript: #"""
            pm.test('Received chained item path', () => {
              pm.expect(pm.response.json().path).to.equal('/items/item-777');
            });
            """#
        )

        let folder = APIFolder(
            name: "Protected",
            postResponseScript: folderPostScript,
            requests: [req1, req2]
        )
        let col = APICollection(
            name: "PM Script Suite",
            auth: APIAuthConfig(kind: .bearer, bearerToken: "{{apiToken}}"),
            preRequestScript: colPreScript,
            folders: [folder]
        )

        let run = await APIRequestRunner.runCollection(col, environment: env)
        XCTAssertEqual(run.summary.results.count, 2)
        XCTAssertEqual(run.summary.passedCount, 2, "Expected both scripted requests to pass: \(run.summary.results.map { ($0.requestName, $0.statusCode, $0.assertionResults, $0.scriptLogs) })")
        XCTAssertEqual(run.summary.failedCount, 0)
        XCTAssertEqual(run.environmentUpdates["apiToken"], "live-pm-token-999")
        XCTAssertEqual(run.environmentUpdates["chainedItem"], "item-777")
        XCTAssertEqual(run.collectionUpdates["traceId"], "trace-42")
        XCTAssertTrue(run.summary.results[0].scriptLogs.contains(where: { $0.message.contains("Pre-request trace set") }))
        XCTAssertEqual(run.summary.results[0].assertionResults.count, 2) // Folder invariant + Request test
        XCTAssertEqual(run.summary.results[1].assertionResults.count, 2) // Folder invariant + Chained test
    }

    // MARK: - 11. Hierarchical Headers (Root Collection → Folder → Subfolder → Request)

    func testHierarchicalHeadersPrecedenceProvenanceExportCodegenAndLiveExecution() async throws {
        // 1. Model hierarchy: Root → Folder → Subfolder → Request (with case-insensitive overrides & disabled headers)
        let leafReq = APIRequestItem(
            name: "Get Admin Report",
            method: .get,
            url: "{{baseUrl}}/report",
            headers: [
                APIKeyValueItem(key: "x-app", value: "request-client"), // overrides Root X-App (case-insensitive)
                APIKeyValueItem(key: "X-Disabled", value: "ignored", isEnabled: false),
                APIKeyValueItem(key: "X-Req", value: "leaf")
            ],
            preRequestScript: #"""
            pm.test('Pre-request sees inherited header', () => {
              pm.expect(pm.request.headers.get('X-Root-Only')).to.equal('from-root-v1');
              pm.expect(pm.request.headers.get('X-Env')).to.equal('subfolder-env');
            });
            pm.request.headers.upsert({ key: 'X-Script-Added', value: 'yes' });
            """#
        )
        let subfolder = APIFolder(
            name: "Admin",
            headers: [
                APIKeyValueItem(key: "X-Env", value: "subfolder-env"), // overrides Folder X-Env
                APIKeyValueItem(key: "X-Role", value: "{{adminRole}}")
            ],
            requests: [leafReq]
        )
        let folder = APIFolder(
            name: "API v2",
            headers: [
                APIKeyValueItem(key: "Accept", value: "application/json"), // overrides Root Accept
                APIKeyValueItem(key: "X-Env", value: "folder-env"),
                APIKeyValueItem(key: "X-Folder", value: "v2")
            ],
            folders: [subfolder]
        )
        var col = APICollection(
            name: "Platform API",
            headers: [
                APIKeyValueItem(key: "X-App", value: "root-app"),
                APIKeyValueItem(key: "Accept", value: "text/plain"),
                APIKeyValueItem(key: "X-Root-Only", value: "from-root-{{apiVer}}"),
                APIKeyValueItem(key: "X-Root-Disabled", value: "nope", isEnabled: false)
            ],
            folders: [folder]
        )

        // Effective merged headers on leaf request
        let effective = col.effectiveHeaders(forRequestID: leafReq.id)
        let effDict = Dictionary(uniqueKeysWithValues: effective.map { ($0.key.lowercased(), ($0.key, $0.value)) })
        XCTAssertEqual(effDict["x-app"]?.0, "x-app")
        XCTAssertEqual(effDict["x-app"]?.1, "request-client")
        XCTAssertEqual(effDict["accept"]?.1, "application/json")
        XCTAssertEqual(effDict["x-root-only"]?.1, "from-root-{{apiVer}}")
        XCTAssertEqual(effDict["x-env"]?.1, "subfolder-env")
        XCTAssertEqual(effDict["x-folder"]?.1, "v2")
        XCTAssertEqual(effDict["x-role"]?.1, "{{adminRole}}")
        XCTAssertEqual(effDict["x-req"]?.1, "leaf")
        XCTAssertNil(effDict["x-disabled"])
        XCTAssertNil(effDict["x-root-disabled"])

        // Provenance / override annotations on leaf request
        let reqInherited = col.inheritedHeaders(forRequestID: leafReq.id)
        let rootApp = try XCTUnwrap(reqInherited.first(where: { $0.item.key == "X-App" && $0.sourceName == "Collection: Platform API" }))
        XCTAssertEqual(rootApp.overriddenBy, "Request")
        let rootAccept = try XCTUnwrap(reqInherited.first(where: { $0.item.key == "Accept" && $0.sourceName == "Collection: Platform API" }))
        XCTAssertEqual(rootAccept.overriddenBy, "Folder: API v2")
        let folderEnv = try XCTUnwrap(reqInherited.first(where: { $0.item.key == "X-Env" && $0.sourceName == "Folder: API v2" }))
        XCTAssertEqual(folderEnv.overriddenBy, "Folder: Admin")
        let subEnv = try XCTUnwrap(reqInherited.first(where: { $0.item.key == "X-Env" && $0.sourceName == "Folder: Admin" }))
        XCTAssertNil(subEnv.overriddenBy)

        // Provenance annotations on subfolder
        let subInherited = col.inheritedHeaders(forFolderID: subfolder.id)
        let folderEnvAtSub = try XCTUnwrap(subInherited.first(where: { $0.item.key == "X-Env" && $0.sourceName == "Folder: API v2" }))
        XCTAssertEqual(folderEnvAtSub.overriddenBy, "This Folder")

        // Variable inspection surfaces {{variables}} used inside inherited root & subfolder headers
        let env = APIEnvironment(name: "Demo", variables: [
            APIEnvironmentVariable(key: "apiVer", initialValue: "v1"),
            APIEnvironmentVariable(key: "adminRole", initialValue: "superadmin")
        ])
        let inspected = APIVariableResolver.inspectVariables(collection: col, environment: env, request: leafReq, effectiveAuth: APIAuthConfig.none)
        let usedKeys = Set(inspected.filter(\.isReferencedInRequest).map(\.key))
        XCTAssertTrue(usedKeys.contains("apiVer"))
        XCTAssertTrue(usedKeys.contains("adminRole"))

        // Code generation includes inherited headers & resolved overrides
        let mergedVars = APIVariableResolver.mergedVariables(collection: col, environment: env)
        let curl = APICodeGenerator.snippet(
            for: leafReq,
            effectiveAuth: .none,
            variables: mergedVars,
            inheritedHeaders: col.inheritedEffectiveHeaders(forRequestID: leafReq.id),
            language: .curl
        )
        XCTAssertTrue(curl.contains("x-app: request-client"))
        XCTAssertFalse(curl.contains("root-app"))
        XCTAssertTrue(curl.contains("X-Root-Only: from-root-v1"))
        XCTAssertTrue(curl.contains("X-Role: superadmin"))

        let pwSuite = APICodeGenerator.generateTestFile(for: col, environment: env, framework: .playwright)
        XCTAssertTrue(pwSuite.content.contains("'X-Folder': 'v2'"))
        XCTAssertTrue(pwSuite.content.contains("'X-Env': 'subfolder-env'"))

        // updateFolder preserves children while updating headers
        var editedSub = subfolder
        editedSub.headers.append(APIKeyValueItem(key: "X-Extra", value: "sub2"))
        XCTAssertTrue(col.updateFolder(editedSub))
        XCTAssertEqual(col.folder(withID: subfolder.id)?.enabledHeaderCount, 3)
        XCTAssertEqual(col.folder(withID: subfolder.id)?.requests.count, 1)

        // Postman v2.1 round-trip preserves collection & folder headers; .http & Insomnia v4 export merged headers
        let pmData = try APIFormatCodec.exportPostmanCollectionV21(col)
        let reimported = try APIFormatCodec.importData(pmData, fileName: "headers.postman_collection.json")
        let roundCol = try XCTUnwrap(reimported.collections.first)
        XCTAssertEqual(roundCol.enabledHeaderCount, 3)
        XCTAssertEqual(roundCol.folders.first?.enabledHeaderCount, 3)
        XCTAssertEqual(roundCol.folders.first?.folders.first?.enabledHeaderCount, 3)

        let httpExport = APIFormatCodec.exportHTTPFile(col)
        XCTAssertTrue(httpExport.contains("X-Root-Only: from-root-{{apiVer}}"))
        XCTAssertTrue(httpExport.contains("X-Env: subfolder-env"))
        XCTAssertTrue(httpExport.contains("x-app: request-client"))
        XCTAssertFalse(httpExport.contains("root-app"))

        // 2. Live localhost execution checks actual headers over the wire
        let pythonExec = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: pythonExec) else { return }

        let serverScript = #"""
        import http.server, json
        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args): pass
            def do_GET(self):
                hdrs = {k.lower(): v for k, v in self.headers.items()}
                body = json.dumps(hdrs).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
        srv = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        print(srv.server_address[1], flush=True)
        srv.serve_forever()
        """#
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonExec)
        proc.arguments = ["-u", "-c", serverScript]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        try proc.run()
        defer { proc.terminate() }

        var portBuf = Data()
        while true {
            let chunk = outPipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            portBuf.append(chunk)
            if portBuf.contains(10) { break }
        }
        let port = try XCTUnwrap(Int((String(data: portBuf, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))

        let liveEnv = APIEnvironment(name: "Live", variables: [
            APIEnvironmentVariable(key: "baseUrl", initialValue: "http://127.0.0.1:\(port)"),
            APIEnvironmentVariable(key: "apiVer", initialValue: "v1"),
            APIEnvironmentVariable(key: "adminRole", initialValue: "superadmin")
        ])

        let run = await APIRequestRunner.runCollection(col, environment: liveEnv)
        let firstResult = try XCTUnwrap(run.summary.results.first)
        XCTAssertEqual(firstResult.statusCode, 200)
        XCTAssertTrue(firstResult.allAssertionsPassed, "Expected pre-request pm.test to pass: \(firstResult.assertionResults)")

        let echoed = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(firstResult.responseBody.utf8)) as? [String: String])
        XCTAssertEqual(echoed["x-app"], "request-client")
        XCTAssertEqual(echoed["accept"], "application/json")
        XCTAssertEqual(echoed["x-root-only"], "from-root-v1")
        XCTAssertEqual(echoed["x-folder"], "v2")
        XCTAssertEqual(echoed["x-env"], "subfolder-env")
        XCTAssertEqual(echoed["x-role"], "superadmin")
        XCTAssertEqual(echoed["x-extra"], "sub2")
        XCTAssertEqual(echoed["x-req"], "leaf")
        XCTAssertEqual(echoed["x-script-added"], "yes")
        XCTAssertNil(echoed["x-disabled"])
        XCTAssertNil(echoed["x-root-disabled"])
    }

    // MARK: - 12. Duplicate Detection & Resolution on Collection & Environment Import

    func testImportDuplicateDetectionAndResolutionForCollectionsAndEnvironments() throws {
        let pinnedEnvID = UUID()
        let existingEnv = APIEnvironment(
            id: pinnedEnvID,
            name: "Staging",
            variables: [
                APIEnvironmentVariable(key: "baseUrl", initialValue: "https://old-staging.example.com"),
                APIEnvironmentVariable(key: "apiSecret", initialValue: "", currentValue: "top-secret-local", isSecret: true),
                APIEnvironmentVariable(key: "localOnly", initialValue: "keep-me")
            ]
        )

        let existingReq = APIRequestItem(name: "List Orders", method: .get, url: "{{baseUrl}}/orders")
        let localOnlyReq = APIRequestItem(name: "Local Debug", method: .get, url: "{{baseUrl}}/debug")
        let existingCol = APICollection(
            name: "Payments API",
            headers: [APIKeyValueItem(key: "X-Client", value: "v1")],
            variables: [APIKeyValueItem(key: "tenant", value: "acme")],
            pinnedEnvironmentID: pinnedEnvID,
            requests: [existingReq, localOnlyReq]
        )

        // 1. Postman round-trip preserves collection `_postman_id` and env `id` -> detects duplicate even if renamed!
        let pmColData = try APIFormatCodec.exportPostmanCollectionV21(existingCol)
        let pmEnvData = try APIFormatCodec.exportPostmanEnvironment(existingEnv, redactSecrets: true)
        var reimportedCol = try XCTUnwrap(APIFormatCodec.importData(pmColData, fileName: "payments.postman_collection.json").collections.first)
        var reimportedEnv = try XCTUnwrap(APIFormatCodec.importData(pmEnvData, fileName: "staging.postman_environment.json").environments.first)
        XCTAssertEqual(reimportedCol.id, existingCol.id)
        XCTAssertEqual(reimportedEnv.id, existingEnv.id)

        // Identical collection defaults to `.skip`
        let identicalPlan = APIImportDuplicateDetector.buildPlan(
            incomingCollections: [.init(item: reimportedCol, sourceFileName: "payments.postman_collection.json")],
            incomingEnvironments: [],
            existingCollections: [existingCol],
            existingEnvironments: [existingEnv]
        )
        XCTAssertTrue(identicalPlan.hasConflicts)
        XCTAssertEqual(identicalPlan.collectionConflicts.count, 1)
        XCTAssertTrue(identicalPlan.collectionConflicts[0].reasons.contains(.sameID))
        XCTAssertTrue(identicalPlan.collectionConflicts[0].diff.isIdentical)
        XCTAssertEqual(identicalPlan.collectionConflicts[0].action, .skip)

        // Rename incoming collection + add a new endpoint + update header -> still detected via sameID, defaults to `.merge`
        reimportedCol.name = "Payments API v2"
        reimportedCol.headers = [APIKeyValueItem(key: "X-Client", value: "v2"), APIKeyValueItem(key: "X-New", value: "1")]
        reimportedCol.requests = [
            APIRequestItem(name: "List Orders", method: .get, url: "{{baseUrl}}/v2/orders"),
            APIRequestItem(name: "Create Order", method: .post, url: "{{baseUrl}}/v2/orders")
        ]

        // Update incoming environment (note `apiSecret` was redacted to "" on export!)
        reimportedEnv.name = "Staging Renamed"
        reimportedEnv.variables[0].initialValue = "https://new-staging.example.com"
        reimportedEnv.variables[0].currentValue = "https://new-staging.example.com"
        reimportedEnv.variables.append(APIEnvironmentVariable(key: "region", initialValue: "eu-west-1"))

        // Also test duplicate within the same batch import + brand-new non-conflicting item
        let batchFirst = APICollection(name: "Billing API", requests: [APIRequestItem(name: "Ping", method: .get, url: "https://billing.test/ping")])
        let batchSecond = APICollection(name: "billing api", requests: [APIRequestItem(name: "Ping", method: .get, url: "https://billing.test/ping")])

        // Also test endpoint-overlap detection with different ID & different name
        let overlapCol = APICollection(
            name: "Completely Different Name",
            requests: [
                APIRequestItem(name: "A", method: .get, url: "{{baseUrl}}/orders"),
                APIRequestItem(name: "B", method: .get, url: "{{baseUrl}}/debug")
            ]
        )

        var plan = APIImportDuplicateDetector.buildPlan(
            incomingCollections: [
                .init(item: reimportedCol, sourceFileName: "payments_v2.json"),
                .init(item: batchFirst, sourceFileName: "billing_1.json"),
                .init(item: batchSecond, sourceFileName: "billing_2.json"),
                .init(item: overlapCol, sourceFileName: "overlap.json")
            ],
            incomingEnvironments: [
                .init(item: reimportedEnv, sourceFileName: "staging_v2.json")
            ],
            existingCollections: [existingCol],
            existingEnvironments: [existingEnv]
        )

        XCTAssertEqual(plan.newCollections.map(\.name), ["Billing API"])
        XCTAssertEqual(plan.collectionConflicts.count, 3)
        XCTAssertEqual(plan.collectionConflicts[0].action, .merge)
        XCTAssertEqual(plan.collectionConflicts[0].diff.addedRequestCount, 1)
        XCTAssertTrue(plan.collectionConflicts[1].reasons.contains(.duplicateInBatch))
        XCTAssertTrue(plan.collectionConflicts[2].reasons.contains(where: { if case .sameEndpoints = $0 { return true }; return false }))

        XCTAssertEqual(plan.environmentConflicts.count, 1)
        XCTAssertTrue(plan.environmentConflicts[0].reasons.contains(.sameID))
        XCTAssertEqual(plan.environmentConflicts[0].diff.preservedSecretKeys, ["apiSecret"])
        XCTAssertEqual(plan.environmentConflicts[0].diff.addedKeys, ["region"])
        XCTAssertEqual(plan.environmentConflicts[0].action, .merge)

        // Apply: merge payments, skip batchSecond, keepBoth overlapCol, merge staging env
        plan.collectionConflicts[1].action = .skip
        plan.collectionConflicts[2].action = .keepBoth

        let applied = APIImportDuplicateDetector.apply(
            plan: plan,
            toCollections: [existingCol],
            environments: [existingEnv]
        )

        XCTAssertEqual(applied.summary.mergedCollections, 1)
        XCTAssertEqual(applied.summary.addedCollections, 1)
        XCTAssertEqual(applied.summary.skippedCollections, 1)
        XCTAssertEqual(applied.summary.copiedCollections, 1)
        XCTAssertEqual(applied.summary.mergedEnvironments, 1)

        // Merged collection preserved pinnedEnvironmentID, localOnly request, existing request ID, updated endpoint & headers, added new endpoint
        let mergedCol = try XCTUnwrap(applied.collections.first(where: { $0.id == existingCol.id }))
        XCTAssertEqual(mergedCol.pinnedEnvironmentID, pinnedEnvID)
        XCTAssertEqual(mergedCol.requests.count, 3)
        XCTAssertEqual(mergedCol.requests.first(where: { $0.name == "List Orders" })?.id, existingReq.id)
        XCTAssertEqual(mergedCol.requests.first(where: { $0.name == "List Orders" })?.url, "{{baseUrl}}/v2/orders")
        XCTAssertNotNil(mergedCol.requests.first(where: { $0.name == "Local Debug" }))
        XCTAssertNotNil(mergedCol.requests.first(where: { $0.name == "Create Order" }))
        XCTAssertEqual(mergedCol.headers.first(where: { $0.key == "X-Client" })?.value, "v2")
        XCTAssertEqual(mergedCol.headers.first(where: { $0.key == "X-New" })?.value, "1")

        // KeepBoth copy has fresh unique UUID & unique name
        let copiedCol = try XCTUnwrap(applied.collections.first(where: { $0.name.hasPrefix("Completely Different Name") }))
        XCTAssertNotEqual(copiedCol.id, overlapCol.id)
        XCTAssertEqual(copiedCol.name, "Completely Different Name (2)")

        // Merged environment preserved ID, local-only key, AND local secret despite redacted blank incoming value!
        let mergedEnv = try XCTUnwrap(applied.environments.first(where: { $0.id == pinnedEnvID }))
        XCTAssertEqual(mergedEnv.variables.first(where: { $0.key == "baseUrl" })?.effectiveValue, "https://new-staging.example.com")
        XCTAssertEqual(mergedEnv.variables.first(where: { $0.key == "apiSecret" })?.effectiveValue, "top-secret-local")
        XCTAssertEqual(mergedEnv.variables.first(where: { $0.key == "localOnly" })?.effectiveValue, "keep-me")
        XCTAssertEqual(mergedEnv.variables.first(where: { $0.key == "region" })?.effectiveValue, "eu-west-1")

        // Test `.replace` preserves collection pinnedEnvironmentID & environment UUID
        var replacePlan = APIImportDuplicateDetector.buildPlan(
            incomingCollections: [.init(item: reimportedCol)],
            incomingEnvironments: [.init(item: APIEnvironment(id: pinnedEnvID, name: "Staging Replaced", variables: [APIEnvironmentVariable(key: "onlyKey", initialValue: "1")]))],
            existingCollections: [mergedCol],
            existingEnvironments: [mergedEnv]
        )
        replacePlan.collectionConflicts[0].action = .replace
        replacePlan.environmentConflicts[0].action = .replace
        let replaced = APIImportDuplicateDetector.apply(plan: replacePlan, toCollections: [mergedCol], environments: [mergedEnv])
        XCTAssertEqual(replaced.collections.first?.id, existingCol.id)
        XCTAssertEqual(replaced.collections.first?.pinnedEnvironmentID, pinnedEnvID)
        XCTAssertEqual(replaced.collections.first?.requests.count, 2)
        XCTAssertEqual(replaced.environments.first?.id, pinnedEnvID)
        XCTAssertEqual(replaced.environments.first?.variables.map(\.key), ["onlyKey"])
    }

    // MARK: - 13. Bulk Edit Codec & Key-Value Tokenization

    func testBulkEditCodecAndKeyValueTokenization() throws {
        // 1. Headers round-trip (`Key: Value`), URL values containing `://`, `//` disabled rows, case-insensitive metadata preservation
        let authHeaderID = UUID()
        let disabledHeaderID = UUID()
        let existingHeaders = [
            APIKeyValueItem(id: authHeaderID, key: "Authorization", value: "Bearer old", description: "Auth token", isEnabled: true, isSecret: true),
            APIKeyValueItem(id: disabledHeaderID, key: "X-Debug", value: "1", description: "Verbose mode", isEnabled: false)
        ]

        let serializedHeaders = APIKeyValueBulkCodec.serialize(existingHeaders, delimiter: .colon)
        XCTAssertEqual(serializedHeaders, "Authorization: Bearer old\n// X-Debug: 1")

        let headerInput = """
        // Pure prose comment without delimiter
        # Multi word note: ignored
        authorization: Bearer {{token}}
        X-Callback-URL: https://example.com:8443/hook?a=1&b=2
        // x-debug: 2
        # X-Legacy: off
        """
        let parsedHeaders = APIKeyValueBulkCodec.parseKeyValueItems(
            headerInput,
            existing: existingHeaders,
            delimiter: .colon,
            caseInsensitiveMatch: true
        )
        XCTAssertEqual(parsedHeaders.count, 4)
        XCTAssertEqual(parsedHeaders[0].id, authHeaderID)
        XCTAssertEqual(parsedHeaders[0].value, "Bearer {{token}}")
        XCTAssertEqual(parsedHeaders[0].description, "Auth token")
        XCTAssertTrue(parsedHeaders[0].isSecret)
        XCTAssertTrue(parsedHeaders[0].isEnabled)
        XCTAssertEqual(parsedHeaders[1].key, "X-Callback-URL")
        XCTAssertEqual(parsedHeaders[1].value, "https://example.com:8443/hook?a=1&b=2")
        XCTAssertEqual(parsedHeaders[2].id, disabledHeaderID)
        XCTAssertEqual(parsedHeaders[2].value, "2")
        XCTAssertEqual(parsedHeaders[2].description, "Verbose mode")
        XCTAssertFalse(parsedHeaders[2].isEnabled)
        XCTAssertEqual(parsedHeaders[3].key, "X-Legacy")
        XCTAssertEqual(parsedHeaders[3].value, "off")
        XCTAssertFalse(parsedHeaders[3].isEnabled)

        // 2. Environments (`.env`, `export`, single/double quotes, Postman `key:value`, disabled `#` vs prose, all 3 target modes, secret preservation & auto-detection)
        let baseURLID = UUID()
        let secretID = UUID()
        let existingEnvVars = [
            APIEnvironmentVariable(id: baseURLID, key: "BASE_URL", initialValue: "https://init.example.com", currentValue: "https://local.example.com", isEnabled: true, isSecret: false),
            APIEnvironmentVariable(id: secretID, key: "EXISTING_KEY", initialValue: "", currentValue: "old-secret", isEnabled: true, isSecret: true)
        ]

        XCTAssertEqual(
            APIKeyValueBulkCodec.serialize(existingEnvVars, target: .both),
            "BASE_URL=https://local.example.com\nEXISTING_KEY=old-secret"
        )
        XCTAssertEqual(
            APIKeyValueBulkCodec.serialize(existingEnvVars, target: .initialOnly),
            "BASE_URL=https://init.example.com\nEXISTING_KEY="
        )

        let envInput = """
        # Production environment file
        # Some human comment: skip me
        export BASE_URL="https://api.example.com:8080/v2"
        EXISTING_KEY='rotated-secret'
        API_TOKEN="brand-new-token"
        callback: https://hooks.example.com/cb?foo=1
        # DEBUG=true
        """

        // `.both` updates initial & current for non-secrets, keeps existing secret's initialValue untouched, and auto-marks new secret keys
        let parsedBoth = APIKeyValueBulkCodec.parseEnvironmentVariables(envInput, existing: existingEnvVars, target: .both)
        XCTAssertEqual(parsedBoth.count, 5)
        XCTAssertEqual(parsedBoth[0].id, baseURLID)
        XCTAssertEqual(parsedBoth[0].initialValue, "https://api.example.com:8080/v2")
        XCTAssertEqual(parsedBoth[0].currentValue, "https://api.example.com:8080/v2")
        XCTAssertEqual(parsedBoth[1].id, secretID)
        XCTAssertTrue(parsedBoth[1].isSecret)
        XCTAssertEqual(parsedBoth[1].initialValue, "")
        XCTAssertEqual(parsedBoth[1].currentValue, "rotated-secret")
        XCTAssertEqual(parsedBoth[2].key, "API_TOKEN")
        XCTAssertTrue(parsedBoth[2].isSecret)
        XCTAssertEqual(parsedBoth[2].initialValue, "")
        XCTAssertEqual(parsedBoth[2].currentValue, "brand-new-token")
        XCTAssertEqual(parsedBoth[3].key, "callback")
        XCTAssertEqual(parsedBoth[3].effectiveValue, "https://hooks.example.com/cb?foo=1")
        XCTAssertEqual(parsedBoth[4].key, "DEBUG")
        XCTAssertFalse(parsedBoth[4].isEnabled)

        // `.currentOnly` leaves `initialValue` unchanged on existing vars and empty on new vars
        let parsedCurrent = APIKeyValueBulkCodec.parseEnvironmentVariables(
            "BASE_URL=https://override.local\nREGION=eu-west-1",
            existing: existingEnvVars,
            target: .currentOnly
        )
        XCTAssertEqual(parsedCurrent[0].initialValue, "https://init.example.com")
        XCTAssertEqual(parsedCurrent[0].currentValue, "https://override.local")
        XCTAssertEqual(parsedCurrent[1].initialValue, "")
        XCTAssertEqual(parsedCurrent[1].currentValue, "eu-west-1")

        // `.initialOnly` leaves `currentValue` unchanged on existing vars
        let parsedInitial = APIKeyValueBulkCodec.parseEnvironmentVariables(
            "BASE_URL=https://shared.example.com",
            existing: existingEnvVars,
            target: .initialOnly
        )
        XCTAssertEqual(parsedInitial[0].initialValue, "https://shared.example.com")
        XCTAssertEqual(parsedInitial[0].currentValue, "https://local.example.com")

        // 3. Query params: single-line raw query string paste + duplicate keys matching distinct existing IDs
        let tag1ID = UUID()
        let tag2ID = UUID()
        let existingParams = [
            APIKeyValueItem(id: tag1ID, key: "tag", value: "alpha"),
            APIKeyValueItem(id: tag2ID, key: "tag", value: "beta")
        ]
        let parsedQuery = APIKeyValueBulkCodec.parseKeyValueItems(
            "?tag=one&tag=two&q=hello%20world&flag",
            existing: existingParams,
            delimiter: .equals,
            allowQueryString: true
        )
        XCTAssertEqual(parsedQuery.count, 4)
        XCTAssertEqual(parsedQuery[0].id, tag1ID)
        XCTAssertEqual(parsedQuery[0].value, "one")
        XCTAssertEqual(parsedQuery[1].id, tag2ID)
        XCTAssertEqual(parsedQuery[1].value, "two")
        XCTAssertEqual(parsedQuery[2].key, "q")
        XCTAssertEqual(parsedQuery[2].value, "hello world")
        XCTAssertEqual(parsedQuery[3].key, "flag")
        XCTAssertEqual(parsedQuery[3].value, "")

        // 4. Multipart form-data preserves attached `filePath` by key
        let fileItemID = UUID()
        let existingMultipart = [
            APIKeyValueItem(id: fileItemID, key: "avatar", value: "photo.png", filePath: "/tmp/photo.png")
        ]
        let parsedMultipart = APIKeyValueBulkCodec.parseKeyValueItems(
            "avatar=photo.png\ncaption=Profile",
            existing: existingMultipart,
            delimiter: .equals
        )
        XCTAssertEqual(parsedMultipart[0].id, fileItemID)
        XCTAssertEqual(parsedMultipart[0].filePath, "/tmp/photo.png")
        XCTAssertNil(parsedMultipart[1].filePath)

        // 5. Key-value syntax tokenization produces keyword (`export`), property (keys), and comment (`#` / `//`) spans
        let sample = """
        export API_KEY=secret
        Authorization: Bearer 123
        # disabled=1
        // X-Off: true
        """
        let spans = CodeSnapshotEngine.tokenize(code: sample, language: APICodeLanguage.keyvalue.tokenizerLanguage)
        XCTAssertTrue(spans.contains(where: { $0.kind == .keyword }))
        XCTAssertTrue(spans.contains(where: { $0.kind == .property }))
        XCTAssertEqual(spans.filter({ $0.kind == .comment }).count, 2)
    }

    // MARK: - 14. Full `pm.collectionVariables.*` VariableScope / VariableList, Delta Resolution, Async Await & Import

    func testCollectionVariablesFullAPIPreRequestDeltasDuplicatesAndAsyncSendRequest() async throws {
        // 1. Complete `pm.collectionVariables.*` VariableScope + `values` VariableList + typed values + scope-first `replaceIn` + destructuring
        let script = #"""
        const { get, set, has, unset, clear, replaceIn, toObject } = pm.collectionVariables;

        pm.test('Initial lookup and scope-first replaceIn', () => {
          pm.expect(get('shared')).to.equal('from-collection');
          pm.expect(has('shared')).to.be.true;
          pm.expect(has('missing')).to.be.false;
          pm.expect(get()).to.be.undefined;
          // Collection scope replaceIn prioritizes collectionVariables over environment
          pm.expect(replaceIn('{{shared}}/{{envOnly}}')).to.equal('from-collection/env-val');
          // pm.variables still follows standard Postman precedence (env > collection)
          pm.expect(pm.variables.get('shared')).to.equal('from-env');
        });

        // In-run typed values (number, boolean, object, array) and `{ key, value }` overload
        set('counter', 10);
        set('flag', false);
        set('meta', { role: 'admin', tags: ['a', 'b'] });
        set({ key: 'objSet', value: 'ok' });

        pm.test('Typed values survive within script execution', () => {
          pm.expect(get('counter')).to.equal(10);
          pm.expect(get('counter') + 5).to.equal(15);
          pm.expect(get('flag')).to.be.false;
          pm.expect(get('meta').role).to.equal('admin');
          pm.expect(get('objSet')).to.equal('ok');
          pm.expect(pm.variables.get('counter')).to.equal(10);
          pm.expect(pm.collectionVariables.replaceIn('n={{counter}}')).to.equal('n=10');
        });

        // VariableList (`values.*`) PropertyList API + direct scope list helpers
        pm.collectionVariables.values.add({ key: 'addedViaList', value: 'v1' });
        pm.collectionVariables.values.upsert({ key: 'addedViaList', value: 'v2' });
        const seenKeys = [];
        pm.collectionVariables.values.each(v => seenKeys.push(v.key));

        pm.test('pm.collectionVariables.values supports PropertyList and Array APIs', () => {
          pm.expect(Array.isArray(pm.collectionVariables.values)).to.be.true;
          pm.expect(pm.collectionVariables.values.all().length).to.equal(pm.collectionVariables.values.count());
          pm.expect(pm.collectionVariables.values.get('addedViaList')).to.equal('v2');
          pm.expect(pm.collectionVariables.values.has('addedViaList', 'v2')).to.be.true;
          pm.expect(pm.collectionVariables.values.one('addedViaList').value).to.equal('v2');
          pm.expect(seenKeys).to.include('addedViaList');
          pm.expect(pm.collectionVariables.keys()).to.include('addedViaList');
          pm.expect(pm.collectionVariables.values.toObject().addedViaList).to.equal('v2');
          pm.expect(toObject(true, false).addedvialist).to.equal('v2');
        });

        // Predicate removal on values list + syncVariablesFrom / syncVariablesTo
        pm.collectionVariables.values.remove(v => v.key === 'removeMe');
        pm.collectionVariables.syncVariablesFrom({ syncedA: 'alpha', syncedB: 'beta' }, true, false);
        const targetObj = {};
        pm.collectionVariables.syncVariablesTo(targetObj);

        pm.test('syncVariablesFrom, syncVariablesTo, remove, and mutations work', () => {
          pm.expect(has('removeMe')).to.be.false;
          pm.expect(targetObj.syncedA).to.equal('alpha');
          pm.expect(targetObj.syncedB).to.equal('beta');
          pm.expect(pm.collectionVariables.mutations.count()).to.be.above(0);
        });

        // repopulate + clear
        pm.collectionVariables.set('ephemeral', '1');
        unset('ephemeral');
        pm.expect(has('ephemeral')).to.be.false;

        // Prune test via syncVariablesFrom(..., true) after reading earlier assertions
        pm.collectionVariables.syncVariablesFrom({ kept: 'yes', num: 42 }, true, true);
        pm.test('syncVariablesFrom prune removes unlisted variables', () => {
          pm.expect(has('shared')).to.be.false;
          pm.expect(has('kept')).to.be.true;
          pm.expect(pm.collectionVariables.count()).to.equal(2);
        });
        """#

        let ctx = APIScriptExecutionContext(
            phase: .preRequest,
            requestID: UUID(),
            requestName: "ColVars Full API",
            method: "GET",
            url: "https://api.example.com/test",
            headers: [:],
            bodyMode: "none",
            rawBody: "",
            authType: "none",
            environmentVariables: ["shared": "from-env", "envOnly": "env-val"],
            collectionVariables: ["shared": "from-collection", "removeMe": "bye"]
        )
        let outcome = await APIScriptRuntime.run(
            scripts: [APIScriptUnit(sourceLabel: "ColVars Test", code: script)],
            context: ctx
        )
        XCTAssertEqual(outcome.assertions.count, 5, "Logs: \(outcome.logs)")
        for a in outcome.assertions {
            XCTAssertTrue(a.passed, "Assertion '\(a.title)' failed: \(a.message ?? "")")
        }
        XCTAssertEqual(outcome.collectionVariables, ["kept": "yes", "num": "42"])
        XCTAssertEqual(outcome.collectionUpdates, ["kept": "yes", "num": "42"])
        XCTAssertTrue(outcome.collectionUnsets.contains("shared"))
        XCTAssertTrue(outcome.collectionUnsets.contains("removeMe"))

        // 2. Duplicate rows & whitespace keys in APICollection.setVariable / unsetVariable
        var dupCol = APICollection(
            name: "Dup Vars",
            variables: [
                APIKeyValueItem(key: "token", value: "disabled-first", isEnabled: false),
                APIKeyValueItem(key: " token ", value: "enabled-second", isEnabled: true)
            ]
        )
        dupCol.setVariable(key: "token", value: "fresh-token")
        let mergedAfterSet = APIVariableResolver.mergedVariables(collection: dupCol, environment: nil)
        XCTAssertEqual(mergedAfterSet["token"], "fresh-token")
        dupCol.unsetVariable(key: "token")
        XCTAssertTrue(dupCol.variables.isEmpty)

        // 3. Postman import supports `id` fallback on collection variables, `enabled: false`, string `exec`, and multiple events
        let pmJSON = #"""
        {
          "info": { "name": "Legacy Postman", "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json" },
          "variable": [
            { "id": "legacyVar", "value": "hello" },
            { "key": "disabledVar", "value": "skip", "enabled": false }
          ],
          "item": [
            {
              "name": "String Exec Req",
              "event": [
                { "listen": "prerequest", "script": { "exec": "pm.collectionVariables.set('a', '1');" } },
                { "listen": "prerequest", "script": { "exec": ["pm.collectionVariables.set('b', '2');"] } },
                { "listen": "prerequest", "disabled": true, "script": { "exec": "pm.collectionVariables.set('c', '3');" } }
              ],
              "request": { "method": "GET", "url": "https://example.com" }
            }
          ]
        }
        """#
        let importedCol = try XCTUnwrap(APIFormatCodec.importData(Data(pmJSON.utf8), fileName: "legacy.json").collections.first)
        XCTAssertEqual(importedCol.variables.first(where: { $0.key == "legacyVar" })?.value, "hello")
        XCTAssertEqual(importedCol.variables.first(where: { $0.key == "disabledVar" })?.isEnabled, false)
        let importedPre = try XCTUnwrap(importedCol.requests.first?.preRequestScript)
        XCTAssertTrue(importedPre.contains("set('a', '1')"))
        XCTAssertTrue(importedPre.contains("set('b', '2')"))
        XCTAssertFalse(importedPre.contains("set('c', '3')"))

        // 4. Live localhost: top-level `await pm.sendRequest(...)` + `pm.collectionVariables.set(...)` alongside
        //    `pm.request.headers.upsert(...)` and `pm.request.url.query.add(...)` MUST resolve fresh header/URL values
        //    AND `pm.collectionVariables.unset(...)` MUST NOT be resurrected by a declarative extractor!
        let pythonExec = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: pythonExec) else { return }

        let serverScript = #"""
        import http.server, json
        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args): pass
            def do_GET(self):
                if self.path == "/fetch-token":
                    body = json.dumps({"token": "fresh-async-tok", "userId": "99"}).encode("utf-8")
                else:
                    body = json.dumps({
                        "path": self.path,
                        "auth": self.headers.get("Authorization", ""),
                        "extra": self.headers.get("X-Extra", ""),
                        "token": "should-not-resurrect"
                    }).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
        srv = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        print(srv.server_address[1], flush=True)
        srv.serve_forever()
        """#
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonExec)
        proc.arguments = ["-u", "-c", serverScript]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        try proc.run()
        defer { proc.terminate() }

        var portBuf = Data()
        while true {
            let chunk = outPipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            portBuf.append(chunk)
            if portBuf.contains(10) { break }
        }
        let port = try XCTUnwrap(Int((String(data: portBuf, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))

        let req = APIRequestItem(
            name: "Async ColVar Request",
            method: .get,
            url: "{{baseUrl}}/users/{{userId}}",
            headers: [APIKeyValueItem(key: "Authorization", value: "Bearer {{token}}")],
            extractors: [APIVariableExtractor(source: .jsonPath, expression: "$.token", targetVariableName: "token", scope: .collection)],
            preRequestScript: #"""
            const res = await pm.sendRequest(pm.collectionVariables.replaceIn('{{baseUrl}}/fetch-token'));
            const data = res.json();
            pm.collectionVariables.set('token', data.token);
            pm.collectionVariables.set('userId', data.userId);
            pm.request.headers.upsert({ key: 'X-Extra', value: 'added-by-script' });
            pm.request.url.query.add({ key: 'trace', value: '{{userId}}' });
            """#,
            postResponseScript: #"""
            pm.collectionVariables.unset('token');
            """#
        )
        let liveCol = APICollection(
            name: "Live ColVars",
            variables: [
                APIKeyValueItem(key: "baseUrl", value: "http://127.0.0.1:\(port)"),
                APIKeyValueItem(key: "token", value: "stale-old-token"),
                APIKeyValueItem(key: "userId", value: "1")
            ],
            requests: [req]
        )

        let run = await APIRequestRunner.runCollection(liveCol, environment: nil)
        let first = try XCTUnwrap(run.summary.results.first)
        XCTAssertEqual(first.statusCode, 200, "Logs: \(first.scriptLogs)")
        let echoed = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(first.responseBody.utf8)) as? [String: String])
        XCTAssertEqual(echoed["auth"], "Bearer fresh-async-tok")
        XCTAssertEqual(echoed["extra"], "added-by-script")
        XCTAssertEqual(echoed["path"], "/users/99?trace=99")
        XCTAssertEqual(run.collectionUpdates["userId"], "99")
        XCTAssertNil(run.collectionUpdates["token"])
        XCTAssertTrue(first.collectionUnsets.contains("token"))
    }

    // MARK: - 15. `pm.execution.*` (`location`, `location.current`, `skipRequest`, `setNextRequest`, `runRequest`)

    func testPMExecutionLocationSkipSetNextRequestLoopAndRunRequest() async throws {
        let pythonExec = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: pythonExec) else {
            throw XCTSkip("python3 not installed on host")
        }

        // Localhost server records every hit path so we can assert skipped requests NEVER hit the wire!
        let serverScript = #"""
        import http.server, json
        hits = []
        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args): pass
            def do_GET(self):
                if self.path == "/hits":
                    body = json.dumps({"hits": hits}).encode("utf-8")
                else:
                    hits.append(self.path)
                    if self.path.startswith("/auth"):
                        role = self.headers.get("X-Role", "")
                        body = json.dumps({"token": "subreq-tok-" + role}).encode("utf-8")
                    else:
                        body = json.dumps({"path": self.path, "auth": self.headers.get("Authorization", "")}).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
        srv = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        print(srv.server_address[1], flush=True)
        srv.serve_forever()
        """#
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonExec)
        proc.arguments = ["-u", "-c", serverScript]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        try proc.run()
        defer { proc.terminate() }

        var portBuf = Data()
        while true {
            let chunk = outPipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            portBuf.append(chunk)
            if portBuf.contains(10) { break }
        }
        let port = try XCTUnwrap(Int((String(data: portBuf, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))

        // Helper saved request invoked via `pm.execution.runRequest(...)` (both by name and by UUID with variable overrides!)
        let authHelperID = UUID()
        let authHelperReq = APIRequestItem(
            id: authHelperID,
            name: "Helper Auth",
            method: .get,
            url: "{{baseUrl}}/auth",
            headers: [APIKeyValueItem(key: "X-Role", value: "{{role}}")],
            postResponseScript: #"""
            pm.collectionVariables.set('subReqToken', pm.response.json().token);
            """#
        )

        // 1. Step 1: verifies hierarchical `pm.execution.location` + `.current`, calls `await pm.execution.runRequest(...)`
        //    with variable override `{ role: 'admin' }`, verifies sub-request's `pm.collectionVariables.set` propagated,
        //    and jumps directly to "Step 3 (Loop)" via `pm.execution.setNextRequest`, skipping "Step 2 (Should Skip)"!
        let step1 = APIRequestItem(
            name: "Step 1 (Entry)",
            method: .get,
            url: "{{baseUrl}}/step1",
            headers: [APIKeyValueItem(key: "Authorization", value: "Bearer {{subReqToken}}")],
            preRequestScript: #"""
            pm.test('pm.execution.location reflects Collection -> Folder -> Request and current scope', () => {
              pm.expect(pm.execution.location).to.eql(['Workflow Suite', 'Main Flow', 'Step 1 (Entry)']);
              pm.expect(pm.execution.location.current).to.equal('Step 1 (Entry)');
              pm.expect(pm.collectionVariables.get('colScopeSeen')).to.equal('Workflow Suite');
              pm.expect(pm.collectionVariables.get('folderScopeSeen')).to.equal('Main Flow');
            });

            const authRes = await pm.execution.runRequest('Helper Auth', { variables: { role: 'admin' } });
            pm.expect(authRes.code).to.equal(200);
            pm.expect(authRes.json().token).to.equal('subreq-tok-admin');
            pm.expect(pm.collectionVariables.get('subReqToken')).to.equal('subreq-tok-admin');
            """#,
            postResponseScript: #"""
            pm.test('Step 1 sent token propagated from pm.execution.runRequest', () => {
              pm.expect(pm.response.json().auth).to.equal('Bearer subreq-tok-admin');
            });
            pm.execution.setNextRequest('Step 2 (SkipMe)');
            """#
        )

        // 2. Step 2: calls `pm.execution.skipRequest()` in pre-request (MUST NOT hit /step2 on server!)
        //    and routes next to "Step 3 (Loop)"!
        let step2Skip = APIRequestItem(
            name: "Step 2 (SkipMe)",
            method: .get,
            url: "{{baseUrl}}/step2-must-not-hit",
            preRequestScript: #"""
            pm.execution.skipRequest();
            pm.execution.setNextRequest('Step 3 (Loop)');
            """#,
            postResponseScript: #"""
            pm.collectionVariables.set('postRanWhenSkipped', 'BAD');
            """#
        )

        // 3. Step 3: loops itself once using `pm.execution.setNextRequest(pm.execution.location.current)`, then stops with `setNextRequest(null)`
        //    so "Step 4 (Unreachable)" never executes!
        let step3Loop = APIRequestItem(
            name: "Step 3 (Loop)",
            method: .get,
            url: "{{baseUrl}}/step3/{{attempt}}",
            preRequestScript: #"""
            const nextAttempt = Number(pm.collectionVariables.get('attempt') || 0) + 1;
            pm.collectionVariables.set('attempt', nextAttempt);
            """#,
            postResponseScript: #"""
            const attempt = Number(pm.collectionVariables.get('attempt'));
            if (attempt < 2) {
              pm.execution.setNextRequest(pm.execution.location.current);
            } else {
              pm.execution.setNextRequest(null);
            }
            """#
        )

        let step4Unreachable = APIRequestItem(
            name: "Step 4 (Unreachable)",
            method: .get,
            url: "{{baseUrl}}/step4-must-not-hit"
        )

        let mainFolder = APIFolder(
            name: "Main Flow",
            preRequestScript: #"""
            pm.collectionVariables.set('folderScopeSeen', pm.execution.location.current);
            """#,
            requests: [step1, step2Skip, step3Loop, step4Unreachable]
        )

        let helperFolder = APIFolder(
            name: "Helpers",
            requests: [authHelperReq]
        )

        let col = APICollection(
            name: "Workflow Suite",
            variables: [
                APIKeyValueItem(key: "baseUrl", value: "http://127.0.0.1:\(port)")
            ],
            preRequestScript: #"""
            pm.collectionVariables.set('colScopeSeen', pm.execution.location.current);
            """#,
            folders: [mainFolder, helperFolder]
        )

        // Run ONLY "Main Flow" folder while passing full `col` as context -> `Helper Auth` in sibling folder is still resolvable!
        let run = await APIRequestRunner.runCollection(col, folderID: mainFolder.id, environment: nil)

        // Expected sequence: Step 1 -> Step 2 (skipped) -> Step 3 (attempt 1) -> Step 3 (attempt 2, stops on null)
        XCTAssertEqual(run.summary.results.map(\.requestName), [
            "Step 1 (Entry)",
            "Step 2 (SkipMe)",
            "Step 3 (Loop)",
            "Step 3 (Loop)"
        ])
        XCTAssertEqual(run.summary.passedCount, 3)
        XCTAssertEqual(run.summary.skippedCount, 1)
        XCTAssertEqual(run.summary.failedCount, 0)
        XCTAssertTrue(run.summary.results[1].isSkipped)
        XCTAssertNil(run.summary.results[1].statusCode)
        XCTAssertNil(run.collectionUpdates["postRanWhenSkipped"])
        XCTAssertEqual(run.collectionUpdates["attempt"], "2")

        // Verify all assertions passed in Step 1
        for a in run.summary.results[0].assertionResults {
            XCTAssertTrue(a.passed, "Assertion '\(a.title)' failed: \(a.message ?? "")")
        }

        // Verify Replay report accurately reflects skipped count & `.skipped` scenario status
        let (report, _) = run.summary.toTimeTravelReport(projectPath: "/tmp", projectName: "Test")
        XCTAssertEqual(report.passedCount, 3)
        XCTAssertEqual(report.skippedCount, 1)
        XCTAssertEqual(report.failedCount, 0)
        XCTAssertEqual(report.scenarios[1].status, .skipped)

        // Verify exact server hit log: `/auth`, `/step1`, `/step3/1`, `/step3/2` — NEITHER `/step2-must-not-hit` NOR `/step4-must-not-hit`!
        let (hitsData, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/hits")!)
        let hitsObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: hitsData) as? [String: [String]])
        XCTAssertEqual(hitsObj["hits"], ["/auth", "/step1", "/step3/1", "/step3/2"])

        // Also test `pm.execution.runRequest` by UUID with callback style on single-request execution!
        let cbReq = APIRequestItem(
            name: "Callback RunRequest",
            method: .get,
            url: "{{baseUrl}}/after-cb",
            preRequestScript: #"""
            pm.execution.runRequest('\#(authHelperID.uuidString)', { variables: [{ key: 'role', value: 'viewer' }] }, (err, res) => {
              pm.test('Callback runRequest by UUID succeeded', () => {
                pm.expect(err).to.be.null;
                pm.expect(res.code).to.equal(200);
                pm.expect(res.json().token).to.equal('subreq-tok-viewer');
              });
            });
            """#
        )
        let singleExec = await APIRequestRunner.execute(
            request: cbReq,
            effectiveAuth: .none,
            variables: ["baseUrl": "http://127.0.0.1:\(port)"],
            collectionVariables: ["baseUrl": "http://127.0.0.1:\(port)"],
            environmentVariables: [:],
            collectionName: col.name,
            currentCollection: col
        )
        XCTAssertEqual(singleExec.statusCode, 200)
        XCTAssertTrue(singleExec.allAssertionsPassed, "Logs: \(singleExec.scriptLogs)")
        XCTAssertEqual(singleExec.collectionUpdates["subReqToken"], "subreq-tok-viewer")
    }

    // MARK: - 16. API Studio Multi-Tab Persistence, Sanitization, Disambiguation & Batch Close

    func testAPIStudioMultiTabModelPersistenceSanitizationAndReorderClose() throws {
        let req1 = APIRequestItem(name: "Get User", method: .get, url: "https://api.example.com/v1/users/1")
        let req2 = APIRequestItem(name: "Get User", method: .post, url: "https://api.example.com/v2/users")
        let reqDeleted = APIRequestItem(name: "Deleted Request", method: .delete, url: "https://api.example.com/old")
        let v1Folder = APIFolder(name: "v1", requests: [req1])
        let v2Folder = APIFolder(name: "v2", requests: [req2])
        let col = APICollection(name: "Users API", folders: [v1Folder, v2Folder])

        let tabCol = APIStudioTab(target: .collection(col.id))
        let tabFolder = APIStudioTab(target: .folder(collectionID: col.id, folderID: v1Folder.id))
        let tabReq1 = APIStudioTab(target: .request(collectionID: col.id, requestID: req1.id), requestSubTabRaw: "Headers", responseSubTabRaw: "Console")
        let tabReq2 = APIStudioTab(target: .request(collectionID: col.id, requestID: req2.id), requestSubTabRaw: "Body", responseSubTabRaw: "Assertions")
        let tabDupReq1 = APIStudioTab(target: .request(collectionID: col.id, requestID: req1.id))
        let tabStale = APIStudioTab(target: .request(collectionID: col.id, requestID: reqDeleted.id))

        // 1. Sanitization drops stale targets, deduplicates repeated targets, and picks deterministic active fallback
        let sanitized = APIStudioTabManager.sanitizedTabs(
            [tabCol, tabFolder, tabReq1, tabDupReq1, tabReq2, tabStale],
            activeTabID: tabStale.id,
            collections: [col]
        )
        XCTAssertEqual(sanitized.tabs.map(\.id), [tabCol.id, tabFolder.id, tabReq1.id, tabReq2.id])
        XCTAssertEqual(sanitized.activeTabID, tabReq2.id)

        // 2. Display info + disambiguating parent hints resolve colliding "Get User" names to "v1" and "v2"
        let infos = try sanitized.tabs.map { tab in
            try XCTUnwrap(APIStudioTabManager.displayInfo(for: tab.target, in: [col]))
        }
        let hints = TabReorderEngine.disambiguatingParentHints(
            names: infos.map(\.title),
            relativePaths: infos.map(\.relativePath)
        )
        XCTAssertNil(hints[0])
        XCTAssertNil(hints[1])
        XCTAssertEqual(hints[2], "v1")
        XCTAssertEqual(hints[3], "v2")
        XCTAssertEqual(infos[2].method, .get)
        XCTAssertEqual(infos[3].method, .post)

        // 3. Drag-reorder and batch close actions via TabReorderEngine
        var tabs = sanitized.tabs
        XCTAssertTrue(TabReorderEngine.move(&tabs, fromIndex: 3, toIndex: 1))
        XCTAssertEqual(tabs.map(\.id), [tabCol.id, tabReq2.id, tabFolder.id, tabReq1.id])

        let closedRight = TabReorderEngine.applyClose(
            tabs,
            activeID: tabReq1.id.uuidString,
            action: .toRight(ofID: tabReq2.id.uuidString),
            id: { $0.id.uuidString }
        )
        XCTAssertEqual(closedRight.remaining.map(\.id), [tabCol.id, tabReq2.id])
        XCTAssertEqual(closedRight.closed.map(\.id), [tabFolder.id, tabReq1.id])
        XCTAssertEqual(closedRight.nextActiveID, tabReq2.id.uuidString)

        let closedOthers = TabReorderEngine.applyClose(
            tabs,
            activeID: tabCol.id.uuidString,
            action: .others(keepingID: tabReq1.id.uuidString),
            id: { $0.id.uuidString }
        )
        XCTAssertEqual(closedOthers.remaining.map(\.id), [tabReq1.id])
        XCTAssertEqual(closedOthers.nextActiveID, tabReq1.id.uuidString)

        // 4. APIStudioWorkspaceData persists openTabs/activeTabID AND remains backwards-compatible with legacy studio.json
        let ws = APIStudioWorkspaceData(
            version: 1,
            collections: [col],
            environments: [],
            activeEnvironmentID: nil,
            openTabs: sanitized.tabs,
            activeTabID: tabReq1.id
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let data = try enc.encode(ws)
        let roundTripped = try dec.decode(APIStudioWorkspaceData.self, from: data)
        XCTAssertEqual(roundTripped.openTabs, sanitized.tabs)
        XCTAssertEqual(roundTripped.activeTabID, tabReq1.id)
        XCTAssertEqual(roundTripped.openTabs[2].requestSubTabRaw, "Headers")
        XCTAssertEqual(roundTripped.openTabs[2].responseSubTabRaw, "Console")

        let legacyJSON = #"{"version":1,"collections":[],"environments":[]}"#
        let decodedLegacy = try dec.decode(APIStudioWorkspaceData.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decodedLegacy.openTabs.isEmpty)
        XCTAssertNil(decodedLegacy.activeTabID)
    }

    // MARK: - 17. Collection Run History Analytics, Diff, Filter & Persistence

    func testCollectionRunHistoryAnalyticsDiffFilterAndPersistence() throws {
        let colID = UUID()
        let folderID = UUID()
        let reqAuthID = UUID()
        let reqOrdersID = UUID()
        let reqSkipID = UUID()

        let prevRun = APICollectionRunSummary(
            collectionID: colID,
            folderID: folderID,
            collectionName: "Payments API / Checkout",
            environmentName: "Staging",
            startedAt: Date().addingTimeInterval(-300),
            finishedAt: Date().addingTimeInterval(-299),
            results: [
                APIExecutionResult(requestID: reqAuthID, requestName: "Auth Login", method: .post, resolvedURL: "https://api.test/auth", statusCode: 500, durationMs: 220),
                APIExecutionResult(requestID: reqOrdersID, requestName: "Create Order", method: .post, resolvedURL: "https://api.test/orders", statusCode: 201, durationMs: 180),
                APIExecutionResult(requestID: reqSkipID, requestName: "Optional Webhook", method: .get, resolvedURL: "https://api.test/hook", isSkipped: true)
            ]
        )

        let hugeBody = String(repeating: "x", count: 40_000)
        let currentRun = APICollectionRunSummary(
            collectionID: colID,
            folderID: folderID,
            collectionName: "Payments API / Checkout",
            environmentName: "Staging",
            startedAt: Date().addingTimeInterval(-30),
            finishedAt: Date().addingTimeInterval(-29),
            results: [
                APIExecutionResult(requestID: reqAuthID, requestName: "Auth Login", method: .post, resolvedURL: "https://api.test/auth", statusCode: 200, responseBody: hugeBody, prettyResponseBody: hugeBody, responseBodyByteCount: 40_000, durationMs: 95),
                APIExecutionResult(requestID: reqOrdersID, requestName: "Create Order", method: .post, resolvedURL: "https://api.test/orders", statusCode: 422, durationMs: 140),
                APIExecutionResult(requestID: reqSkipID, requestName: "Optional Webhook", method: .get, resolvedURL: "https://api.test/hook", isSkipped: true)
            ]
        )

        // 1. Summary computed metrics
        XCTAssertEqual(currentRun.totalCount, 3)
        XCTAssertEqual(currentRun.passedCount, 1)
        XCTAssertEqual(currentRun.failedCount, 1)
        XCTAssertEqual(currentRun.skippedCount, 1)
        XCTAssertEqual(currentRun.passRate, 50.0, accuracy: 0.01)
        XCTAssertEqual(currentRun.avgDurationMs, 117)
        XCTAssertEqual(currentRun.p95DurationMs, 140)
        XCTAssertEqual(currentRun.totalBytesReceived, 40_000)
        XCTAssertEqual(currentRun.status, .failed)

        // 2. Diff vs previous run detects newly fixed, newly failed, status changes, and duration improvement
        let diff = APICollectionRunAnalytics.diff(current: currentRun, previous: prevRun)
        XCTAssertEqual(diff.newlyFixedRequests, ["Auth Login"])
        XCTAssertEqual(diff.newlyFailedRequests, ["Create Order"])
        XCTAssertEqual(diff.durationDeltaMs, (95 + 140) - (220 + 180))
        XCTAssertEqual(diff.statusChanges.count, 2)

        // 3. Trend & filter/sort helpers
        let trend = APICollectionRunAnalytics.trend(for: [currentRun, prevRun])
        XCTAssertEqual(trend.totalRuns, 2)
        XCTAssertEqual(trend.passingRuns, 0)
        XCTAssertEqual(trend.fastestDurationMs, 235)
        XCTAssertEqual(trend.slowestDurationMs, 400)

        let failedOnly = APICollectionRunAnalytics.filterAndSort(currentRun.results, filter: .failed)
        XCTAssertEqual(failedOnly.map(\.requestName), ["Create Order"])
        let slowestFirst = APICollectionRunAnalytics.filterAndSort(currentRun.results, filter: .all, sort: .slowestFirst)
        XCTAssertEqual(slowestFirst.first?.requestName, "Create Order")
        let searched = APICollectionRunAnalytics.filterAndSort(currentRun.results, filter: .all, query: "422")
        XCTAssertEqual(searched.map(\.requestName), ["Create Order"])

        // 4. APIStudioStore run history persistence round-trips cleanly & bounds huge bodies
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("ceptra-run-hist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = APIStudioStore(fallbackDirectory: tmpDir)
        store.saveRunHistory([currentRun, prevRun], workspaceRoot: tmpDir)
        let loaded = store.loadRunHistory(workspaceRoot: tmpDir)
        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded[0].id, currentRun.id)
        XCTAssertEqual(loaded[0].folderID, folderID)
        XCTAssertTrue(loaded[0].results[0].responseBody.contains("truncated in run history"))
        XCTAssertLessThan(loaded[0].results[0].responseBody.count, 35_000)
    }

    func testLoadTestingEngineHistogramProfilesDataK6AndPersistence() async throws {
        // 1. Precision Latency Histogram accuracy & merging
        var histA = APILoadLatencyHistogram()
        for ms in 1...100 { histA.record(ms) }
        XCTAssertEqual(histA.count, 100)
        XCTAssertEqual(histA.minMs, 1)
        XCTAssertEqual(histA.maxMs, 100)
        XCTAssertEqual(histA.avgMs, 50.5, accuracy: 0.01)
        XCTAssertEqual(histA.percentile(0.50), 50.5, accuracy: 1.5)
        XCTAssertEqual(histA.percentile(0.95), 95.5, accuracy: 1.5)
        XCTAssertEqual(histA.percentile(0.99), 99.5, accuracy: 1.5)

        var histB = APILoadLatencyHistogram()
        histB.record(450)
        histB.record(1800)
        histA.merge(histB)
        XCTAssertEqual(histA.count, 102)
        XCTAssertEqual(histA.maxMs, 1800)
        XCTAssertFalse(histA.distributionBuckets().isEmpty)

        // 2. Load profile VU scheduling curves
        let rampCfg = APILoadTestConfig(profile: .rampUp, virtualUsers: 20, initialVirtualUsers: 2, durationSeconds: 20, rampDurationSeconds: 10)
        XCTAssertEqual(rampCfg.desiredVUs(atElapsedSeconds: 0), 2)
        XCTAssertEqual(rampCfg.desiredVUs(atElapsedSeconds: 5), 11)
        XCTAssertEqual(rampCfg.desiredVUs(atElapsedSeconds: 12), 20)
        XCTAssertFalse(rampCfg.previewCurvePoints().isEmpty)

        let spikeCfg = APILoadTestConfig(profile: .spike, virtualUsers: 50, initialVirtualUsers: 4, durationSeconds: 30, spikeStartSeconds: 10, spikeDurationSeconds: 5)
        XCTAssertEqual(spikeCfg.desiredVUs(atElapsedSeconds: 5), 4)
        XCTAssertEqual(spikeCfg.desiredVUs(atElapsedSeconds: 12), 50)
        XCTAssertEqual(spikeCfg.desiredVUs(atElapsedSeconds: 20), 4)

        let peakCfg = APILoadTestConfig(profile: .peak, virtualUsers: 30, initialVirtualUsers: 2, durationSeconds: 30, rampDurationSeconds: 10)
        XCTAssertEqual(peakCfg.desiredVUs(atElapsedSeconds: 0), 2)
        XCTAssertEqual(peakCfg.desiredVUs(atElapsedSeconds: 15), 30)
        XCTAssertEqual(peakCfg.desiredVUs(atElapsedSeconds: 30), 2)

        // 3. CSV & JSON iterationData parsing
        let csvRaw = #"""
        userId,role,note
        u1,admin,"hello, world"
        u2,viewer,"quoted ""ok"""
        """#
        let csvParsed = APILoadDataParser.parseCSV(csvRaw)
        XCTAssertEqual(csvParsed.columns, ["userId", "role", "note"])
        XCTAssertEqual(csvParsed.rows.count, 2)
        XCTAssertEqual(csvParsed.rows[0]["note"], "hello, world")
        XCTAssertEqual(csvParsed.rows[1]["note"], "quoted \"ok\"")

        let jsonParsed = try APILoadDataParser.parseJSON(#"[{"id":1,"active":true},{"id":2,"active":false}]"#)
        XCTAssertEqual(jsonParsed.rows.count, 2)
        XCTAssertEqual(jsonParsed.rows[0]["id"], "1")
        XCTAssertEqual(jsonParsed.rows[1]["active"], "false")

        // 4. Live concurrent load test against threaded localhost HTTP server
        let pythonExec = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: pythonExec) else { return }

        let serverScript = #"""
        import http.server, json, socketserver

        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            def log_message(self, *args): pass
            def do_GET(self):
                if self.path.startswith("/fail"):
                    body = b'{"error":"simulated failure"}'
                    self.send_response(503)
                else:
                    body = json.dumps({
                        "ok": True,
                        "path": self.path,
                        "hdr": self.headers.get("X-Load-Test", "")
                    }).encode("utf-8")
                    self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        class ThreadedServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
            daemon_threads = True
            allow_reuse_address = True

        srv = ThreadedServer(("127.0.0.1", 0), Handler)
        print(srv.server_address[1], flush=True)
        srv.serve_forever()
        """#

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonExec)
        proc.arguments = ["-u", "-c", serverScript]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        try proc.run()
        defer { proc.terminate() }

        var portBuf = Data()
        while true {
            let chunk = outPipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            portBuf.append(chunk)
            if portBuf.contains(10) { break }
        }
        let port = try XCTUnwrap(Int((String(data: portBuf, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))

        let okReq = APIRequestItem(
            name: "Get User",
            method: .get,
            url: "{{baseUrl}}/users/{{userId}}",
            assertions: [
                APIAssertionRule(target: .statusCode, op: .equals, expectedValue: "200"),
                APIAssertionRule(target: .jsonPath, property: "$.hdr", op: .equals, expectedValue: "ceptra-root")
            ],
            postResponseScript: #"""
            pm.test("iterationData userId populated", () => {
              const uid = pm.iterationData.get("userId");
              pm.expect(uid).to.be.a("string");
              pm.expect(pm.response.json().path).to.include(uid);
            });
            """#
        )
        let failReq = APIRequestItem(
            name: "Flaky Endpoint",
            method: .get,
            url: "{{baseUrl}}/fail"
        )
        let collection = APICollection(
            name: "Load Suite",
            headers: [APIKeyValueItem(key: "X-Load-Test", value: "ceptra-root")],
            requests: [okReq, failReq]
        )
        let env = APIEnvironment(
            name: "Localhost",
            variables: [APIEnvironmentVariable(key: "baseUrl", initialValue: "http://127.0.0.1:\(port)")]
        )

        final class SnapshotCounter: @unchecked Sendable {
            private let lock = NSLock()
            var count = 0
            func bump() { lock.lock(); count += 1; lock.unlock() }
        }
        let snapCounter = SnapshotCounter()

        // 4a. Closed-model multi-VU load test (with scripts, assertions, and iterationData)
        let loadCfg = APILoadTestConfig(
            profile: .fixed,
            virtualUsers: 4,
            durationSeconds: 3,
            connectionMode: .sharedPool,
            runScripts: true,
            runAssertions: true,
            thresholds: [
                APILoadThreshold(metric: .p95Ms, op: .lessThan, targetValue: 5000),
                APILoadThreshold(metric: .errorRatePercent, op: .lessThan, targetValue: 5.0)
            ]
        )
        let summary = await APILoadTestEngine.run(
            collection: collection,
            target: .collection(collectionID: collection.id),
            environment: env,
            config: loadCfg,
            dataRows: csvParsed.rows
        ) { _ in
            snapCounter.bump()
        }

        XCTAssertGreaterThan(summary.totalRequests, 4)
        XCTAssertGreaterThan(summary.successCount, 2)
        XCTAssertGreaterThan(summary.errorCount, 2)
        XCTAssertEqual(summary.endpointMetrics.count, 2)
        let okMetrics = try XCTUnwrap(summary.endpointMetrics.first(where: { $0.requestID == okReq.id }))
        XCTAssertEqual(okMetrics.errorCount, 0)
        XCTAssertGreaterThan(okMetrics.assertionPassedCount, 0)
        let failMetrics = try XCTUnwrap(summary.endpointMetrics.first(where: { $0.requestID == failReq.id }))
        XCTAssertEqual(failMetrics.statusCodeCounts[503], failMetrics.totalRequests)
        XCTAssertFalse(summary.failureSamples.isEmpty)
        XCTAssertGreaterThan(snapCounter.count, 0)
        XCTAssertFalse(summary.allThresholdsPassed) // 50% error rate fails < 5% SLA gate

        // 4b. Open-model constantArrivalRate against single healthy endpoint (should pass SLA!)
        let openCfg = APILoadTestConfig(
            profile: .constantArrivalRate,
            virtualUsers: 8,
            targetRPS: 20,
            durationSeconds: 3,
            connectionMode: .sharedPool,
            runScripts: false,
            runAssertions: true,
            thresholds: [
                APILoadThreshold(metric: .p95Ms, op: .lessThan, targetValue: 2000),
                APILoadThreshold(metric: .errorRatePercent, op: .lessThan, targetValue: 1.0)
            ]
        )
        let openSummary = await APILoadTestEngine.run(
            collection: collection,
            target: .request(collectionID: collection.id, requestID: okReq.id),
            environment: env,
            config: openCfg,
            dataRows: csvParsed.rows
        )
        XCTAssertGreaterThan(openSummary.totalRequests, 10)
        XCTAssertEqual(openSummary.errorCount, 0)
        XCTAssertTrue(openSummary.allThresholdsPassed)

        // 5. Baseline diff, HTML/CSV reports & Grafana k6 script generation
        let diff = APILoadTestAnalytics.diff(current: openSummary, baseline: summary)
        XCTAssertLessThan(diff.errorRateDeltaPercent, 0)
        let html = APILoadTestAnalytics.exportHTML(summary: openSummary, baselineDiff: diff)
        XCTAssertTrue(html.contains("SLA PASSED"))
        XCTAssertTrue(html.contains("Get User"))
        let csvReport = APILoadTestAnalytics.exportCSV(summary: openSummary)
        XCTAssertTrue(csvReport.contains("Section,Method,Endpoint"))

        let k6 = APICodeGenerator.generateK6LoadTestScript(
            for: collection,
            target: .collection(collectionID: collection.id),
            environment: env,
            config: openCfg
        )
        XCTAssertTrue(k6.suggestedFileName.hasSuffix("_load_test.js"))
        XCTAssertTrue(k6.content.contains("constant-arrival-rate"))
        XCTAssertTrue(k6.content.contains("http_req_duration"))
        XCTAssertTrue(k6.content.contains("X-Load-Test"))

        // 6. Sidecar load-history.json persistence round-trip
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("ceptra-load-hist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = APIStudioStore(fallbackDirectory: tmpDir)
        store.saveLoadTestHistory([openSummary, summary], workspaceRoot: tmpDir)
        let loadedHistory = store.loadLoadTestHistory(workspaceRoot: tmpDir)
        XCTAssertEqual(loadedHistory.count, 2)
        XCTAssertEqual(loadedHistory[0].id, openSummary.id)
        XCTAssertEqual(loadedHistory[0].requestID, okReq.id)
        XCTAssertEqual(loadedHistory[1].id, summary.id)
    }

    func testOAuth2BrowserPKCELoopbackDiscoveryRefreshJWTAndCodecs() async throws {
        // 1. PKCE S256 & State generation
        let pkce = APIOAuth2Manager.generatePKCE()
        XCTAssertGreaterThanOrEqual(pkce.codeVerifier.count, 43)
        XCTAssertFalse(pkce.codeVerifier.contains("="))
        XCTAssertFalse(pkce.codeChallenge.contains("="))
        XCTAssertFalse(pkce.codeChallenge.contains("+"))
        XCTAssertFalse(pkce.codeChallenge.contains("/"))
        XCTAssertEqual(pkce.method, "S256")

        // 2. Keycloak JWT decoding (header + payload + realm_access & resource_access roles)
        let headerJSON = #"{"alg":"RS256","typ":"JWT","kid":"kc-key-1"}"#
        let payloadJSON = #"{"sub":"user-123","preferred_username":"alice","email":"alice@acme.io","iss":"https://kc.acme.io/realms/demo","azp":"web-spa","exp":1893456000,"realm_access":{"roles":["admin","qa"]},"resource_access":{"orders-api":{"roles":["orders:write"]}}}"#
        let fakeJWT = "\(APIOAuth2Manager.base64URLEncode(Data(headerJSON.utf8))).\(APIOAuth2Manager.base64URLEncode(Data(payloadJSON.utf8))).sig"
        let jwt = try XCTUnwrap(APIJWTInspector.decode(fakeJWT))
        XCTAssertEqual(jwt.algorithm, "RS256")
        XCTAssertEqual(jwt.keyID, "kc-key-1")
        XCTAssertEqual(jwt.preferredUsername, "alice")
        XCTAssertEqual(jwt.email, "alice@acme.io")
        XCTAssertEqual(jwt.displayPrincipal, "alice")
        XCTAssertTrue(jwt.roles.contains("admin"))
        XCTAssertTrue(jwt.roles.contains("orders-api:orders:write"))

        // 3. Callback URL parsing (query code, fragment implicit token, state mismatch, provider error)
        let codeCallback = try XCTUnwrap(URL(string: "http://127.0.0.1:49200/callback?code=abc123&state=xyz"))
        let parsedCode = try APIOAuth2Manager.parseCallbackURL(codeCallback, expectedState: "xyz", grantType: .authorizationCodePKCE)
        XCTAssertEqual(parsedCode, .authorizationCode(code: "abc123", state: "xyz"))

        XCTAssertThrowsError(try APIOAuth2Manager.parseCallbackURL(codeCallback, expectedState: "wrong", grantType: .authorizationCodePKCE)) { err in
            XCTAssertEqual(err as? APIOAuth2Error, .stateMismatch)
        }

        let fragCallback = try XCTUnwrap(URL(string: "https://myapp.dev/callback#access_token=imp-tok&expires_in=300&state=s1"))
        let parsedImplicit = try APIOAuth2Manager.parseCallbackURL(fragCallback, expectedState: "s1", grantType: .implicit)
        if case .implicitToken(let bundle) = parsedImplicit {
            XCTAssertEqual(bundle.accessToken, "imp-tok")
        } else {
            XCTFail("Expected implicit token result")
        }
        XCTAssertTrue(APIOAuth2Manager.matchesRedirectURI(candidate: fragCallback, expectedRedirectURI: "https://myapp.dev/callback"))

        // 4. Live localhost Mock Keycloak OIDC Server: Discovery + PKCE Loopback Server + Auto-Refresh + Client Credentials
        let pythonExec = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: pythonExec) else { return }

        let mockKeycloakScript = #"""
        import base64, hashlib, http.server, json, socketserver, urllib.parse

        ISSUED = {}
        VALID_TOKENS = set()

        def make_jwt(username, token_id):
            h = base64.urlsafe_b64encode(json.dumps({"alg": "HS256", "typ": "JWT"}).encode()).decode().rstrip("=")
            p = base64.urlsafe_b64encode(json.dumps({
                "sub": "u-" + username,
                "preferred_username": username,
                "jti": token_id,
                "realm_access": {"roles": ["developer"]}
            }).encode()).decode().rstrip("=")
            return f"{h}.{p}.sig"

        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            def log_message(self, *args): pass

            def send_json(self, code, obj):
                body = json.dumps(obj).encode("utf-8")
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def do_GET(self):
                parsed = urllib.parse.urlparse(self.path)
                base = f"http://127.0.0.1:{self.server.server_address[1]}"
                if parsed.path == "/realms/demo/.well-known/openid-configuration":
                    self.send_json(200, {
                        "issuer": f"{base}/realms/demo",
                        "authorization_endpoint": f"{base}/realms/demo/protocol/openid-connect/auth",
                        "token_endpoint": f"{base}/realms/demo/protocol/openid-connect/token",
                        "end_session_endpoint": f"{base}/realms/demo/protocol/openid-connect/logout",
                        "scopes_supported": ["openid", "profile", "email"],
                        "code_challenge_methods_supported": ["S256"]
                    })
                    return
                if parsed.path == "/realms/demo/protocol/openid-connect/auth":
                    qs = urllib.parse.parse_qs(parsed.query)
                    redirect_uri = qs.get("redirect_uri", [""])[0]
                    state = qs.get("state", [""])[0]
                    challenge = qs.get("code_challenge", [""])[0]
                    code = "kc-code-777"
                    ISSUED[code] = {"challenge": challenge, "redirect_uri": redirect_uri}
                    sep = "&" if "?" in redirect_uri else "?"
                    loc = f"{redirect_uri}{sep}code={code}&state={urllib.parse.quote(state)}"
                    self.send_response(302)
                    self.send_header("Location", loc)
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                if parsed.path == "/api/protected":
                    auth = self.headers.get("Authorization", "")
                    if auth.startswith("Bearer ") and auth[7:] in VALID_TOKENS:
                        self.send_json(200, {"authorized": True, "token": auth[7:]})
                    else:
                        self.send_json(401, {"error": "unauthorized"})
                    return
                self.send_json(404, {"error": "not_found"})

            def do_POST(self):
                length = int(self.headers.get("Content-Length", "0"))
                raw = self.rfile.read(length).decode("utf-8")
                form = urllib.parse.parse_qs(raw)
                grant = form.get("grant_type", [""])[0]

                if grant == "authorization_code":
                    code = form.get("code", [""])[0]
                    verifier = form.get("code_verifier", [""])[0]
                    rec = ISSUED.get(code)
                    if not rec:
                        self.send_json(400, {"error": "invalid_grant", "error_description": "Unknown code"})
                        return
                    expected = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode("utf-8")).digest()).decode("utf-8").rstrip("=")
                    if expected != rec["challenge"]:
                        self.send_json(400, {"error": "invalid_grant", "error_description": "PKCE mismatch"})
                        return
                    tok = make_jwt("kc_alice", "tok-initial")
                    VALID_TOKENS.add(tok)
                    self.send_json(200, {
                        "access_token": tok,
                        "refresh_token": "kc-refresh-1",
                        "id_token": make_jwt("kc_alice", "id-1"),
                        "token_type": "Bearer",
                        "expires_in": 300
                    })
                    return

                if grant == "refresh_token":
                    rt = form.get("refresh_token", [""])[0]
                    if rt != "kc-refresh-1":
                        self.send_json(400, {"error": "invalid_grant", "error_description": "Bad refresh token"})
                        return
                    tok = make_jwt("kc_alice", "tok-refreshed")
                    VALID_TOKENS.add(tok)
                    self.send_json(200, {
                        "access_token": tok,
                        "refresh_token": "kc-refresh-2",
                        "token_type": "Bearer",
                        "expires_in": 300
                    })
                    return

                if grant == "client_credentials":
                    cid = form.get("client_id", [""])[0]
                    csec = form.get("client_secret", [""])[0]
                    if cid == "svc-client" and csec == "svc-secret":
                        tok = make_jwt("service-account", "tok-cc")
                        VALID_TOKENS.add(tok)
                        self.send_json(200, {"access_token": tok, "token_type": "Bearer", "expires_in": 300})
                    else:
                        self.send_json(401, {"error": "invalid_client"})
                    return

                self.send_json(400, {"error": "unsupported_grant_type"})

        class ThreadedServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
            daemon_threads = True
            allow_reuse_address = True

        srv = ThreadedServer(("127.0.0.1", 0), Handler)
        print(srv.server_address[1], flush=True)
        srv.serve_forever()
        """#

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonExec)
        proc.arguments = ["-u", "-c", mockKeycloakScript]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        try proc.run()
        defer { proc.terminate() }

        var portBuf = Data()
        while true {
            let chunk = outPipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            portBuf.append(chunk)
            if portBuf.contains(10) { break }
        }
        let kcPort = try XCTUnwrap(Int((String(data: portBuf, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
        let kcBase = "http://127.0.0.1:\(kcPort)"

        // 4a. OIDC Discovery
        let discovered = try await APIOAuth2Manager.discoverOIDC(issuerURL: "\(kcBase)/realms/demo")
        XCTAssertTrue(discovered.authorizationEndpoint.hasSuffix("/protocol/openid-connect/auth"))
        XCTAssertTrue(discovered.tokenEndpoint.hasSuffix("/protocol/openid-connect/token"))
        XCTAssertTrue(discovered.endSessionEndpoint?.hasSuffix("/protocol/openid-connect/logout") == true)

        // 4b. Loopback Callback Server (auto port 0) + PKCE Browser Flow Simulation + Favicon Probe Resilience
        let loopback = try await APIOAuth2LoopbackServer.start(forRedirectURI: "http://127.0.0.1:0/callback")
        XCTAssertGreaterThan(loopback.boundPort, 0)

        let oauthConfig = APIOAuth2Config(
            grantType: .authorizationCodePKCE,
            browserMode: .systemBrowserLoopback,
            issuerURL: "\(kcBase)/realms/demo",
            authorizationURL: discovered.authorizationEndpoint,
            tokenURL: discovered.tokenEndpoint,
            logoutURL: discovered.endSessionEndpoint ?? "",
            clientID: "my-keycloak-spa",
            redirectURI: loopback.effectiveRedirectURI,
            scope: "openid profile email",
            autoRefresh: true,
            syncVariableName: "kc_access_token"
        )
        let state = APIOAuth2Manager.generateState()
        let authURL = try APIOAuth2Manager.buildAuthorizationURL(
            config: oauthConfig,
            variables: [:],
            pkce: pkce,
            state: state,
            overrideRedirectURI: loopback.effectiveRedirectURI
        )

        // Simulate browser: probe /favicon.ico on loopback first (must be ignored), then visit authURL (302 redirects to loopback)
        let browserTask = Task {
            let sess = URLSession(configuration: .ephemeral)
            defer { sess.finishTasksAndInvalidate() }
            if let favURL = URL(string: "http://127.0.0.1:\(loopback.boundPort)/favicon.ico") {
                _ = try? await sess.data(from: favURL)
            }
            _ = try? await sess.data(from: authURL)
        }
        let capturedCallback = try await loopback.waitForCallback(timeoutSeconds: 10)
        _ = await browserTask.value

        let parsedCb = try APIOAuth2Manager.parseCallbackURL(capturedCallback, expectedState: state, grantType: .authorizationCodePKCE)
        guard case .authorizationCode(let authCode, _) = parsedCb else {
            return XCTFail("Expected authorizationCode callback")
        }
        let initialBundle = try await APIOAuth2Manager.exchangeAuthorizationCode(
            config: oauthConfig,
            variables: [:],
            code: authCode,
            redirectURI: loopback.effectiveRedirectURI,
            pkceVerifier: pkce.codeVerifier
        )
        XCTAssertEqual(initialBundle.refreshToken, "kc-refresh-1")
        XCTAssertEqual(initialBundle.inspectJWT()?.preferredUsername, "kc_alice")

        // 4c. APIRequestRunner injects cached OAuth2 token AND silently refreshes when expired!
        let memStore = InMemoryOAuth2TokenStore()
        let envID = UUID()
        memStore.save(initialBundle, forKey: oauthConfig.cacheKey(environmentID: envID))

        let protectedReq = APIRequestItem(name: "Protected API", method: .get, url: "\(kcBase)/api/protected")
        let oauthAuth = APIAuthConfig(kind: .oauth2, oauth2: oauthConfig)

        let res1 = await APIRequestRunner.execute(
            request: protectedReq,
            effectiveAuth: oauthAuth,
            variables: [:],
            environmentID: envID,
            oauth2TokenStore: memStore
        )
        XCTAssertEqual(res1.statusCode, 200)
        XCTAssertTrue(res1.responseBody.contains(initialBundle.accessToken))

        // Force expiry and verify automatic silent refresh_token rotation + syncVariableName update
        var expiredBundle = initialBundle
        expiredBundle.expiresAt = Date().addingTimeInterval(-30)
        memStore.save(expiredBundle, forKey: oauthConfig.cacheKey(environmentID: envID))

        let res2 = await APIRequestRunner.execute(
            request: protectedReq,
            effectiveAuth: oauthAuth,
            variables: [:],
            environmentID: envID,
            oauth2TokenStore: memStore
        )
        XCTAssertEqual(res2.statusCode, 200)
        let updatedCached = try XCTUnwrap(memStore.token(forKey: oauthConfig.cacheKey(environmentID: envID)))
        XCTAssertEqual(updatedCached.refreshToken, "kc-refresh-2")
        XCTAssertNotEqual(updatedCached.accessToken, initialBundle.accessToken)
        XCTAssertTrue(res2.responseBody.contains(updatedCached.accessToken))
        XCTAssertEqual(res2.environmentUpdates["kc_access_token"], updatedCached.accessToken)

        // 4d. Client Credentials headless auto-fetch
        let ccConfig = APIOAuth2Config(
            grantType: .clientCredentials,
            tokenURL: discovered.tokenEndpoint,
            clientID: "svc-client",
            clientSecret: "svc-secret"
        )
        let ccRes = await APIRequestRunner.execute(
            request: protectedReq,
            effectiveAuth: APIAuthConfig(kind: .oauth2, oauth2: ccConfig),
            variables: [:],
            environmentID: envID,
            oauth2TokenStore: memStore
        )
        XCTAssertEqual(ccRes.statusCode, 200)

        // 5. Postman v2.1 & Insomnia v4 OAuth2 export/import round-trip (without leaking clientSecret)
        var secretOAuth = oauthConfig
        secretOAuth.clientSecret = "super-secret"
        let colWithOAuth = APICollection(
            name: "Keycloak Collection",
            auth: APIAuthConfig(kind: .oauth2, oauth2: secretOAuth),
            requests: [protectedReq]
        )
        let pmData = try APIFormatCodec.exportPostmanCollectionV21(colWithOAuth)
        let pmImported = try XCTUnwrap(APIFormatCodec.importData(pmData, fileName: "kc.postman.json").collections.first)
        XCTAssertEqual(pmImported.auth.kind, .oauth2)
        XCTAssertEqual(pmImported.auth.oauth2.grantType, .authorizationCodePKCE)
        XCTAssertEqual(pmImported.auth.oauth2.clientID, "my-keycloak-spa")
        XCTAssertEqual(pmImported.auth.oauth2.clientSecret, "") // secrets not exported

        let insData = try APIFormatCodec.exportInsomniaV4(collection: colWithOAuth, environment: nil)
        let insImported = try XCTUnwrap(APIFormatCodec.importData(insData, fileName: "kc.insomnia.json").collections.first)
        let insReqAuth = try XCTUnwrap(insImported.requests.first?.auth)
        XCTAssertEqual(insReqAuth.kind, .oauth2)
        XCTAssertEqual(insReqAuth.oauth2.clientID, "my-keycloak-spa")

        // 6. FileBackedOAuth2TokenStore persistence round-trip
        let tmpTokensURL = FileManager.default.temporaryDirectory.appendingPathComponent("ceptra-oauth-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpTokensURL) }
        let fileStore1 = FileBackedOAuth2TokenStore(fileURL: tmpTokensURL)
        fileStore1.save(updatedCached, forKey: "slot-1")
        let fileStore2 = FileBackedOAuth2TokenStore(fileURL: tmpTokensURL)
        XCTAssertEqual(fileStore2.token(forKey: "slot-1")?.accessToken, updatedCached.accessToken)
    }

    func testDragAndDropFileResolverHandlesFilesFoldersSymlinksReferenceURLsAndCaps() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ceptra-drop-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // 1. Create a realistic dropped folder with mixed API formats, nested folder, hidden .env, junk, & VCS dirs
        let folder = root.appendingPathComponent("export-pack", isDirectory: true)
        let nested = folder.appendingPathComponent("nested", isDirectory: true)
        let gitDir = folder.appendingPathComponent(".git", isDirectory: true)
        let nodeMods = folder.appendingPathComponent("node_modules", isDirectory: true)
        let emptyDir = root.appendingPathComponent("empty-folder", isDirectory: true)
        let fakePackage = root.appendingPathComponent("Demo.rtfd", isDirectory: true)
        for dir in [folder, nested, gitDir, nodeMods, emptyDir, fakePackage] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let sampleCol = APICollection(
            name: "Dropped Orders API",
            requests: [APIRequestItem(name: "List Orders", method: .get, url: "https://api.example.com/orders")]
        )
        let postmanData = try APIFormatCodec.exportPostmanCollectionV21(sampleCol)
        let postmanFile = folder.appendingPathComponent("orders.postman_collection.json")
        try postmanData.write(to: postmanFile)

        let dotEnvFile = folder.appendingPathComponent(".env.staging")
        try "BASE_URL=https://staging.example.com\nAPI_KEY=demo123\n".write(to: dotEnvFile, atomically: true, encoding: .utf8)

        let httpFile = nested.appendingPathComponent("smoke.http")
        try "GET https://api.example.com/health\n".write(to: httpFile, atomically: true, encoding: .utf8)

        let curlScript = nested.appendingPathComponent("login.sh")
        try "#!/usr/bin/env bash\ncurl -X POST https://api.example.com/login -d '{}'\n".write(to: curlScript, atomically: true, encoding: .utf8)

        // Files that MUST be silently skipped during folder expansion
        try "Just a readme file".write(to: folder.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)
        try "#!/bin/sh\necho hello\n".write(to: folder.appendingPathComponent("build.sh"), atomically: true, encoding: .utf8)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: folder.appendingPathComponent("logo.png"))
        try Data([0x00, 0x01]).write(to: folder.appendingPathComponent(".DS_Store"))
        try postmanData.write(to: gitDir.appendingPathComponent("ignored.json"))
        try postmanData.write(to: nodeMods.appendingPathComponent("ignored.json"))
        try postmanData.write(to: fakePackage.appendingPathComponent("inside-pkg.json"))

        // Symlink loop inside folder must NOT cause infinite recursion
        let loopLink = nested.appendingPathComponent("loop-parent")
        try fm.createSymbolicLink(at: loopLink, withDestinationURL: folder)

        // Extensionless file dropped directly MUST still be accepted
        let extensionlessCurl = root.appendingPathComponent("quick-curl")
        try "curl https://api.example.com/ping".write(to: extensionlessCurl, atomically: true, encoding: .utf8)

        // Oversized file guard
        let bigFile = root.appendingPathComponent("huge.json")
        try Data(repeating: 0x20, count: 2048).write(to: bigFile)

        // 2. Finder file-reference URL (`file:///.file/id=...`) normalizes back to real path & filename
        let fileRefURL = try XCTUnwrap((postmanFile as NSURL).fileReferenceURL())
        let normalizedRef = try XCTUnwrap(APIImportFileResolver.normalizeFileURL(fileRefURL))
        XCTAssertEqual(normalizedRef.lastPathComponent, "orders.postman_collection.json")
        XCTAssertFalse(normalizedRef.absoluteString.contains("/.file/id="))

        // 3. Resolve folder + duplicate file-ref URL + extensionless direct file in one batch
        let resolved = APIImportFileResolver.resolve(urls: [folder, fileRefURL, extensionlessCurl])
        XCTAssertTrue(resolved.errors.isEmpty, "Unexpected errors: \(resolved.errors)")
        let resolvedNames = resolved.files.map(\.lastPathComponent)
        XCTAssertEqual(resolvedNames.count, 5, "Expected deduplicated 4 folder files + 1 direct extensionless file, got \(resolvedNames)")
        XCTAssertTrue(resolvedNames.contains("orders.postman_collection.json"))
        XCTAssertTrue(resolvedNames.contains(".env.staging"))
        XCTAssertTrue(resolvedNames.contains("smoke.http"))
        XCTAssertTrue(resolvedNames.contains("login.sh"))
        XCTAssertTrue(resolvedNames.contains("quick-curl"))
        XCTAssertFalse(resolvedNames.contains("README.txt"))
        XCTAssertFalse(resolvedNames.contains("build.sh"))
        XCTAssertFalse(resolvedNames.contains("ignored.json"))
        XCTAssertFalse(resolvedNames.contains(".DS_Store"))

        // 4. Every resolved file parses cleanly via APIFormatCodec
        var parsedCollections = 0
        var parsedEnvs = 0
        for fileURL in resolved.files {
            let outcome = try APIFormatCodec.importData(Data(contentsOf: fileURL), fileName: fileURL.lastPathComponent)
            parsedCollections += outcome.collections.count
            parsedEnvs += outcome.environments.count
        }
        XCTAssertEqual(parsedCollections, 4) // postman + http + curl script + extensionless curl
        XCTAssertEqual(parsedEnvs, 1) // .env.staging

        // 5. Error paths: empty folder, package bundle, missing file, non-file URL, size cap, & file count cap
        let missingFile = root.appendingPathComponent("does-not-exist.json")
        let remoteURL = try XCTUnwrap(URL(string: "https://example.com/collection.json"))
        let errRes = APIImportFileResolver.resolve(
            urls: [emptyDir, fakePackage, missingFile, remoteURL, bigFile],
            maxFileBytes: 1024
        )
        XCTAssertTrue(errRes.files.isEmpty)
        XCTAssertEqual(errRes.errors.count, 5)
        XCTAssertTrue(errRes.errors.contains(where: { $0.contains("No supported API files found") }))
        XCTAssertTrue(errRes.errors.contains(where: { $0.contains("Package bundles cannot be imported") }))
        XCTAssertTrue(errRes.errors.contains(where: { $0.contains("File not found") }))
        XCTAssertTrue(errRes.errors.contains(where: { $0.contains("Only local files") }))
        XCTAssertTrue(errRes.errors.contains(where: { $0.contains("exceeds") }))

        let cappedRes = APIImportFileResolver.resolve(urls: [folder], maxFiles: 2)
        XCTAssertEqual(cappedRes.files.count, 2)
        XCTAssertTrue(cappedRes.errors.contains(where: { $0.contains("only the first 2 files") }))

        // 6. Known extension classifier check
        XCTAssertTrue(APIImportFileResolver.hasKnownAPIImportExtension(URL(fileURLWithPath: "/tmp/col.json")))
        XCTAssertTrue(APIImportFileResolver.hasKnownAPIImportExtension(URL(fileURLWithPath: "/tmp/trace.har")))
        XCTAssertTrue(APIImportFileResolver.hasKnownAPIImportExtension(URL(fileURLWithPath: "/tmp/api.http")))
        XCTAssertTrue(APIImportFileResolver.hasKnownAPIImportExtension(URL(fileURLWithPath: "/tmp/api.rest")))
        XCTAssertTrue(APIImportFileResolver.hasKnownAPIImportExtension(URL(fileURLWithPath: "/tmp/req.curl")))
        XCTAssertTrue(APIImportFileResolver.hasKnownAPIImportExtension(URL(fileURLWithPath: "/tmp/.env")))
        XCTAssertTrue(APIImportFileResolver.hasKnownAPIImportExtension(URL(fileURLWithPath: "/tmp/.env.production")))
        XCTAssertFalse(APIImportFileResolver.hasKnownAPIImportExtension(URL(fileURLWithPath: "/tmp/photo.png")))
        XCTAssertFalse(APIImportFileResolver.hasKnownAPIImportExtension(URL(fileURLWithPath: "/tmp/.DS_Store")))
    }
}
