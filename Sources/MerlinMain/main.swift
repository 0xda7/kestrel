// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

// `merlin` — headless kernel CLI. Supports both offline plumbing smoke checks
// (`merlin --task "<goal>"`) and live end-to-end agent execution against a
// running llama-server (`merlin --task "<goal>" --port 8080 --model ...`).

import Foundation
import KestrelCore

@main
struct MerlinCLI {
    struct Options {
        var goal: String?
        var workspaceRoot: URL?
        var maxTurns = 12
        var port: Int?
        var serverURLString: String?
        var modelPath = "local-model"
        var apiKey: String?
        var apiKeyFile: String?
        var verifyCommand: String?
        var jsonOutput = false
    }

    static func main() async {
        let arguments = CommandLine.arguments
        var opts = Options()

        var index = 1
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--task":
                index += 1
                guard index < arguments.count else { fail("--task requires a goal string") }
                opts.goal = arguments[index]
            case "--workspace":
                index += 1
                guard index < arguments.count else { fail("--workspace requires a directory path") }
                opts.workspaceRoot = URL(fileURLWithPath: arguments[index], isDirectory: true)
            case "--max-turns":
                index += 1
                guard index < arguments.count, let parsed = Int(arguments[index]), parsed > 0 else {
                    fail("--max-turns requires a positive integer")
                }
                opts.maxTurns = parsed
            case "--port":
                index += 1
                guard index < arguments.count, let parsed = Int(arguments[index]), (1...65535).contains(parsed) else {
                    fail("--port requires a valid TCP port (1-65535)")
                }
                opts.port = parsed
            case "--server-url":
                index += 1
                guard index < arguments.count else { fail("--server-url requires an http(s) URL") }
                opts.serverURLString = arguments[index]
            case "--model":
                index += 1
                guard index < arguments.count else { fail("--model requires a GGUF path or model name") }
                opts.modelPath = arguments[index]
            case "--api-key":
                index += 1
                guard index < arguments.count else { fail("--api-key requires a key string") }
                opts.apiKey = arguments[index]
            case "--api-key-file":
                index += 1
                guard index < arguments.count else { fail("--api-key-file requires a path") }
                opts.apiKeyFile = arguments[index]
            case "--verify-cmd":
                index += 1
                guard index < arguments.count else { fail("--verify-cmd requires a shell command") }
                opts.verifyCommand = arguments[index]
            case "--json":
                opts.jsonOutput = true
            case "--help", "-h":
                print(usage)
                return
            default:
                fail("unknown argument: \(arg)")
            }
            index += 1
        }

        guard let goal = opts.goal else {
            print(usage)
            return
        }

        if opts.port == nil && opts.serverURLString == nil {
            await runPlumbingProbe(goal: goal, options: opts)
        } else {
            await runLive(goal: goal, options: opts)
        }
    }

    private static func runPlumbingProbe(goal: String, options: Options) async {
        let taskID = "cli-" + UUID().uuidString.prefix(8)
        do {
            let root = options.workspaceRoot ?? MerlinWorkspace.defaultRoot(taskID: taskID)
            let workspace = try MerlinWorkspace(root: root, taskID: taskID)
            let ledgerURL = workspace.rootURL.appendingPathComponent(MerlinLedger.fileName)
            let ledger = try MerlinLedger(url: ledgerURL)
            let spine = MerlinTaskSpine(goal: goal, planSketch: [], maxTurns: options.maxTurns)
            let kernel = MerlinKernel(workspace: workspace, ledger: ledger, spine: spine,
                                      configuration: MerlinKernel.Configuration(maxTurns: options.maxTurns))

            let listing = await registryListing(kernel: kernel)
            if options.jsonOutput {
                emitJSON([
                    "mode": "plumbing",
                    "workspace": workspace.rootPath,
                    "ledger": ledgerURL.path,
                    "probe": listing,
                    "status": "ready",
                ])
                return
            }

            print("workspace: \(workspace.rootPath)")
            print("ledger:    \(ledgerURL.path)")
            print("spine:")
            for line in spine.systemPrompt(turn: 1, digest: ledger.digest(goal: goal)).split(separator: "\n") {
                print("  \(line)")
            }
            print("fs_list probe via registry: \(listing)")
            print()
            print("kernel plumbing ready — pass --port <N> or --server-url <URL> --model <path> to execute a live run")
        } catch {
            FileHandle.standardError.write(Data("merlin: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func runLive(goal: String, options: Options) async {
        let taskID = "cli-" + UUID().uuidString.prefix(8)
        let endpointString = options.serverURLString ?? "http://127.0.0.1:\(options.port ?? 8080)"
        guard let serverURL = URL(string: endpointString) else {
            fail("invalid --server-url: \(endpointString)")
        }

        let resolvedKey: String? = {
            if let k = options.apiKey, !k.isEmpty { return k }
            if let path = options.apiKeyFile,
               let content = try? String(contentsOfFile: path, encoding: .utf8) {
                let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            let host = (serverURL.host ?? "").lowercased()
            if host == "127.0.0.1" || host == "localhost" || host == "::1" {
                return LlamaServerActor.defaultLocalAPIKey()
            }
            return nil
        }()

        do {
            let root = options.workspaceRoot ?? MerlinWorkspace.defaultRoot(taskID: taskID)
            let workspace = try MerlinWorkspace(root: root, taskID: taskID)
            let ledgerURL = workspace.rootURL.appendingPathComponent(MerlinLedger.fileName)
            let ledger = try MerlinLedger(url: ledgerURL)
            let spine = MerlinTaskSpine(goal: goal, planSketch: [], maxTurns: options.maxTurns)
            let profile = MerlinProfileStore().profile(for: options.modelPath)
            let maxTokens = max(2048, profile.minCompletionTokens + MerlinModelProfile.actionHeadroom)
            let actor = try LlamaServerActor(
                serverURL: serverURL,
                modelPath: options.modelPath,
                profile: profile,
                apiKey: resolvedKey,
                maxTokens: maxTokens
            )

            let jsonMode = options.jsonOutput
            let config = MerlinKernel.Configuration(maxTurns: options.maxTurns) { event in
                guard !jsonMode else { return }
                let msg: String
                switch event {
                case .turnStarted(let turn):
                    msg = "[turn \(turn)] requesting next action...\n"
                case .callExecuted(let call, let summary):
                    msg = "[tool \(call.name)] \(summary)\n"
                case .blocker(let text):
                    msg = "[blocker] \(text)\n"
                case .completed(let outcome):
                    msg = "[completed:\(outcome.status.rawValue)] \(outcome.turnsUsed)/\(outcome.maxTurns) turns\n"
                }
                FileHandle.standardError.write(Data(msg.utf8))
            }

            let kernel = MerlinKernel(workspace: workspace, ledger: ledger, spine: spine, configuration: config)
            kernel.guardian = MerlinResultGuardian(workspace: workspace, ledger: ledger)
            kernel.completionVerifier = MerlinVerifier(
                workspace: workspace,
                client: LlamaVerifierClient(serverURL: serverURL, apiKey: resolvedKey),
                configuration: MerlinVerifier.Configuration(
                    modelCheckEnabled: true,
                    skipModelWhenLedgerUnchanged: true,
                    requireNonEmptyArtifacts: true,
                    verificationCommand: options.verifyCommand
                )
            )

            let outcome = await kernel.run(actor: actor)
            if options.jsonOutput {
                emitJSON([
                    "mode": "live",
                    "workspace": workspace.rootPath,
                    "ledger": ledgerURL.path,
                    "status": outcome.status.rawValue,
                    "turnsUsed": outcome.turnsUsed,
                    "maxTurns": outcome.maxTurns,
                    "summary": outcome.summary,
                ])
            } else {
                print("workspace: \(workspace.rootPath)")
                print("ledger:    \(ledgerURL.path)")
                print("status:    \(outcome.status.rawValue) (\(outcome.turnsUsed)/\(outcome.maxTurns) turns)")
                print("summary:\n\(outcome.summary)")
            }
            exit(outcome.status == .completed ? 0 : 1)
        } catch {
            FileHandle.standardError.write(Data("merlin: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func emitJSON(_ object: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            print(String(decoding: data, as: UTF8.self))
        }
    }

    private static func registryListing(kernel: MerlinKernel) async -> String {
        do {
            return try await kernel.registry.execute(name: "fs_list",
                                                     argumentsJSON: #"{"path": "."}"#,
                                                     turn: 0)
        } catch {
            return "probe failed: \(error)"
        }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("merlin: \(message)\n".utf8))
        exit(2)
    }

    private static var usage: String {
        """
        merlin --task "<goal>" [--port <N> | --server-url <URL>] [--model <path-or-name>] [--workspace <dir>] [--max-turns <N>] [--api-key <key> | --api-key-file <path>] [--verify-cmd <cmd>] [--json]

        Without --port/--server-url: verifies offline sandbox, ledger, spine, and tool registry plumbing.
        With --port or --server-url: executes the full verified Merlin agent loop against a running OpenAI-compatible / llama-server endpoint.
        """
    }
}
