import XCTest
@testable import Speakmore

final class MockAgentRuntime: AgentRuntime {
    let name = "Mock"
    let isAvailable = true
    let availabilityDescription = "Mock runtime available"

    var oneShotResponse: Result<String, Error> = .success("""
    {
      "understanding": "Mock understanding",
      "tasks": [
        {"id":"t1","title":"Mock task","description":"Mock description"}
      ]
    }
    """)

    var detachedResponse: Result<String, Error> = .success("Mock detached result")
    private(set) var oneShotPrompts: [String] = []
    private(set) var sentMessages: [String] = []

    func makeSession(systemPrompt: String, workingDirectory: String) -> AgentRuntimeSession {
        AgentRuntimeSession(systemPrompt: systemPrompt, workingDirectory: workingDirectory)
    }

    func sendMessage(
        _ text: String,
        in session: AgentRuntimeSession,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        sentMessages.append(text)
        session.history.append(.init(role: .user, content: text))
        let response = "Mock reply: \(text)"
        session.history.append(.init(role: .assistant, content: response))
        completion(.success(response))
    }

    func runOneShot(
        userPrompt: String,
        systemPrompt: String,
        workingDirectory: String,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        oneShotPrompts.append(userPrompt)
        completion(oneShotResponse)
    }

    func runDetachedTask(
        _ request: AgentRuntimeDetachedTaskRequest,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        completion(detachedResponse)
    }
}

final class SecretaryServiceTests: XCTestCase {
    func testCurrentPlanningContextIncludesLiveDraft() {
        let service = SecretaryService()

        service.feedTranscript("Discussed launch tasks.")
        service.feedTranscript("Tom, draft the follow-up email.", isPartial: true)

        XCTAssertEqual(
            service.currentPlanningContext(),
            "Discussed launch tasks. Tom, draft the follow-up email."
        )
    }

    func testCommittedTranscriptClearsLiveDraft() {
        let service = SecretaryService()

        service.feedTranscript("Tom, make a list", isPartial: true)
        XCTAssertEqual(service.liveDraftText, "Tom, make a list")

        service.feedTranscript("Tom, make a list of action items")

        XCTAssertTrue(service.liveDraftText.isEmpty)
        XCTAssertEqual(service.transcriptBuffer.last, "Tom, make a list of action items")
    }

    func testCurrentPlanningContextUsesFullSnapshot() {
        let service = SecretaryService()

        service.feedTranscript("First handled sentence.")
        service.feedTranscript("New sentence to plan.")
        service.feedTranscript("And a live draft.", isPartial: true)

        XCTAssertEqual(
            service.currentPlanningContext(),
            "First handled sentence. New sentence to plan. And a live draft."
        )
        XCTAssertEqual(service.currentIntentContext(), service.currentPlanningContext())
    }

    func testCurrentIntentContextUsesEntireSessionSnapshot() {
        let service = SecretaryService()

        service.feedTranscript("Meeting intro.")
        service.feedTranscript("We are discussing Glass ML.")
        service.feedTranscript("How do we deal with this Agent Tom?", isPartial: true)

        XCTAssertEqual(
            service.currentIntentContext(),
            "Meeting intro. We are discussing Glass ML. How do we deal with this Agent Tom?"
        )
        XCTAssertEqual(service.currentPlanningContext(), service.currentIntentContext())
    }

    func testResetClearsSecretaryIntentState() {
        let service = SecretaryService()

        service.feedTranscript("Tom, draft a note", isPartial: true)
        service.feedTranscript("Discussed deadlines.")
        service.reset()

        XCTAssertTrue(service.liveDraftText.isEmpty)
        XCTAssertTrue(service.transcriptBuffer.isEmpty)
        XCTAssertFalse(service.lastIntentDecision.addressed)
        XCTAssertFalse(service.lastIntentDecision.readyToAct)
    }

    func testRefreshPendingTasksReplacesPendingAndPreservesCompleted() {
        let service = SecretaryService()

        service.tasks = [
            SecretaryTask(
                id: "done",
                title: "Conduct literature survey on glass substrate ML systems",
                description: "Existing completed task",
                status: .done,
                result: "Completed",
                createdAt: Date()
            ),
            SecretaryTask(
                id: "old-pending",
                title: "Assess market potential for glass substrate in ML/AI research",
                description: "Old pending task",
                status: .pending,
                result: nil,
                createdAt: Date()
            )
        ]

        service.refreshPendingTasks(
            with: [
                PlannedTaskSeed(
                    title: "Assess market potential for glass substrate in ML/AI research",
                    description: "Refreshed pending task"
                ),
                PlannedTaskSeed(
                    title: "Identify research opportunities for Glass ML",
                    description: "New pending task"
                ),
                PlannedTaskSeed(
                    title: "Identify research opportunities for Glass ML",
                    description: "Duplicate new pending task"
                )
            ]
        )

        XCTAssertEqual(service.tasks.count, 3)
        XCTAssertEqual(service.tasks.filter { $0.status == .pending }.count, 2)
        XCTAssertEqual(service.tasks.filter { $0.status == .done }.count, 1)
    }

    func testAddDemoTaskInsertsSinglePendingTaskWithoutDuplicates() {
        let service = SecretaryService()

        service.addDemoTask()
        service.addDemoTask()

        XCTAssertEqual(service.tasks.count, 1)
        XCTAssertEqual(service.tasks.first?.title, "Do literature survey of MLSys works")
        XCTAssertEqual(service.tasks.first?.status, .pending)
    }

    func testRuleBasedIntentDecisionKeepsIncompleteCanYouWaiting() {
        let service = SecretaryService()

        let decision = service.ruleBasedIntentDecision(
            triggerText: "First of all, we should do some literature survey. Agent Tom, can you",
            context: "First of all, we should do some literature survey."
        )

        XCTAssertEqual(
            decision,
            SecretaryIntentDecision(
                addressed: true,
                readyToAct: false,
                confidence: 0.98,
                reason: "addressed but incomplete"
            )
        )
    }

    func testRuleBasedIntentDecisionTreatsContinuationAsAddressed() {
        let service = SecretaryService()

        let decision = service.ruleBasedIntentDecision(
            triggerText: "this still feels too eager",
            context: "Agent Tom.",
            continuationActive: true
        )

        XCTAssertEqual(
            decision,
            SecretaryIntentDecision(
                addressed: true,
                readyToAct: false,
                confidence: 0.82,
                reason: "continuing request"
            )
        )
    }

    func testRuleBasedIntentDecisionAllowsContinuationToBecomeReady() {
        let service = SecretaryService()

        let decision = service.ruleBasedIntentDecision(
            triggerText: "can you draft the follow-up now",
            context: "Agent Tom.",
            continuationActive: true
        )

        XCTAssertEqual(
            decision,
            SecretaryIntentDecision(
                addressed: true,
                readyToAct: true,
                confidence: 0.97,
                reason: "clear direct request"
            )
        )
    }

    func testRuleBasedIntentDecisionTreatsQuestionEndingWithWakeWordAsReady() {
        let service = SecretaryService()

        let decision = service.ruleBasedIntentDecision(
            triggerText: "So how do we deal with this Agent Tom?",
            context: "We are talking about the ChatGPT endpoint and token throughput."
        )

        XCTAssertEqual(
            decision,
            SecretaryIntentDecision(
                addressed: true,
                readyToAct: true,
                confidence: 0.97,
                reason: "clear direct request"
            )
        )
    }

    func testNormalizedIntentDecisionClampsBareWakeWordToWaiting() {
        let service = SecretaryService()

        let decision = service.normalizedIntentDecision(
            SecretaryIntentDecision(
                addressed: true,
                readyToAct: true,
                confidence: 0.95,
                reason: "clear direct request"
            ),
            triggerText: "Now, okay, great. So next thing is that we wanted to actually conduct some experiment. Agent Tom."
        )

        XCTAssertEqual(
            decision,
            SecretaryIntentDecision(
                addressed: true,
                readyToAct: false,
                confidence: 0.98,
                reason: "addressed but incomplete"
            )
        )
    }

    func testTranscriptionEngineKeepsQuotaErrorOverSocketDisconnect() {
        let engine = TranscriptionEngine()

        engine.recordError("quota_exceeded: You have exceeded your quota.")
        engine.recordError("The operation couldn’t be completed. Socket is not connected")

        XCTAssertEqual(engine.errorMessage, "quota_exceeded: You have exceeded your quota.")
    }

    func testCommitPendingTranscriptIgnoresProviderEcho() {
        let engine = TranscriptionEngine()

        engine.store.updatePartial("Agent Tom, do the thing")
        engine.commitPendingTranscript()

        XCTAssertTrue(engine.shouldIgnoreCommittedTranscriptEcho("Agent Tom, do the thing"))
        XCTAssertFalse(engine.shouldIgnoreCommittedTranscriptEcho("Agent Tom, do the thing"))
    }

    func testExplicitCommitModeBuffersTranscriptWithoutAutoPlanning() {
        let planningExpectation = expectation(description: "planning should not run")
        planningExpectation.isInverted = true

        let service = SecretaryService(
            runtime: MockAgentRuntime(),
            workingDirectory: "/tmp",
            planningExecutor: { _, _, _ in
                planningExpectation.fulfill()
            }
        )

        let originalPlanningKey = SecretaryService.apiKey
        SecretaryService.apiKey = "test-key"
        defer { SecretaryService.apiKey = originalPlanningKey }

        service.isListening = true
        service.triggerMode = .explicitCommit
        service.feedTranscript("Agent Tom, summarize the current discussion.")

        wait(for: [planningExpectation], timeout: 0.7)

        XCTAssertEqual(service.transcriptBuffer, ["Agent Tom, summarize the current discussion."])
        XCTAssertTrue(service.tasks.isEmpty)
        XCTAssertTrue(service.awaitingExplicitCommit)
    }

    func testRequestExecutionCommitPlansBufferedDraft() {
        let runtime = MockAgentRuntime()
        let expectation = expectation(description: "planning completes")
        var capturedPrompt = ""

        let service = SecretaryService(
            runtime: runtime,
            workingDirectory: "/tmp",
            planningExecutor: { prompt, _, completion in
                capturedPrompt = prompt
                completion(.success("""
                {
                  "understanding": "Mock understanding",
                  "tasks": [
                    {"id":"t1","title":"Mock task","description":"Mock description"}
                  ]
                }
                """))
            }
        )

        let originalPlanningKey = SecretaryService.apiKey
        SecretaryService.apiKey = "test-key"
        defer { SecretaryService.apiKey = originalPlanningKey }

        service.isListening = true
        service.triggerMode = .explicitCommit
        service.feedTranscript("Agent Tom, draft the follow-up summary.", isPartial: true)

        service.requestExecutionCommit()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)

        XCTAssertTrue(service.liveDraftText.isEmpty)
        XCTAssertEqual(service.transcriptBuffer, ["Agent Tom, draft the follow-up summary."])
        XCTAssertEqual(service.lastIntentDecision.reason, "explicit commit")
        XCTAssertEqual(service.tasks.first?.title, "Mock task")
        XCTAssertTrue(capturedPrompt.contains("Agent Tom, draft the follow-up summary."))
    }

    func testSecretaryExplicitCommitIgnoresProviderEcho() {
        let service = SecretaryService()

        service.feedTranscript("Agent Tom, do the thing.", isPartial: true)

        XCTAssertTrue(service.commitPendingDraft())
        XCTAssertTrue(service.shouldIgnoreManualCommitEcho("Agent Tom, do the thing."))
        XCTAssertFalse(service.shouldIgnoreManualCommitEcho("Agent Tom, do the thing."))
    }

    func testParsePlanResponseHandlesBareJsonEndingAtClosingBrace() {
        let raw = """
        {
          "understanding": "Tom should organize the meeting tasks.",
          "tasks": [
            {"id": "t1", "title": "Organize notes", "description": "Create structured meeting notes"}
          ]
        }
        """

        let plan = SecretaryService.parsePlanResponse(from: raw)

        XCTAssertEqual(
            plan,
            SecretaryService.ParsedPlanResponse(
                understanding: "Tom should organize the meeting tasks.",
                tasks: [
                    PlannedTaskSeed(
                        title: "Organize notes",
                        description: "Create structured meeting notes"
                    )
                ]
            )
        )
    }

    func testParsePlanResponseHandlesTrailingSuffix() {
        let raw = """
        {
          "understanding": "Tom should organize the meeting tasks.",
          "tasks": [
            {"id": "t1", "title": "Organize notes", "description": "Create structured meeting notes"}
          ]
        }
        trailing debug text
        """

        let plan = SecretaryService.parsePlanResponse(from: raw)

        XCTAssertEqual(
            plan,
            SecretaryService.ParsedPlanResponse(
                understanding: "Tom should organize the meeting tasks.",
                tasks: [
                    PlannedTaskSeed(
                        title: "Organize notes",
                        description: "Create structured meeting notes"
                    )
                ]
            )
        )
    }

    func testParseIntentDecisionHandlesStatsSuffix() {
        let raw = """
        {
          "addressed": true,
          "ready_to_act": true,
          "confidence": 0.95,
          "reason": "clear direct request"
        }
        <|stats|>{"created_at":1773044939.9528208,"done":true}
        """

        let decision = SecretaryService.parseIntentDecision(from: raw)

        XCTAssertEqual(
            decision,
            SecretaryIntentDecision(
                addressed: true,
                readyToAct: true,
                confidence: 0.95,
                reason: "clear direct request"
            )
        )
    }

    func testParseIntentDecisionHandlesBareJsonEndingAtClosingBrace() {
        let raw = #"{"addressed":false,"ready_to_act":false,"confidence":0.95,"reason":"ambient conversation"}"#

        let decision = SecretaryService.parseIntentDecision(from: raw)

        XCTAssertEqual(
            decision,
            SecretaryIntentDecision(
                addressed: false,
                readyToAct: false,
                confidence: 0.95,
                reason: "ambient conversation"
            )
        )
    }

    func testTriggerPlanningUsesInjectedPlanningExecutorAndIncludesTaskState() {
        let runtime = MockAgentRuntime()
        let expectation = expectation(description: "planning completes")
        var capturedPrompt = ""
        var capturedSystemPrompt = ""

        let service = SecretaryService(
            runtime: runtime,
            workingDirectory: "/tmp",
            planningExecutor: { prompt, systemPrompt, completion in
                capturedPrompt = prompt
                capturedSystemPrompt = systemPrompt
                completion(.success("""
                {
                  "understanding": "Mock understanding",
                  "tasks": [
                    {"id":"t1","title":"Mock task","description":"Mock description"}
                  ]
                }
                """))
            }
        )

        let originalPlanningKey = SecretaryService.apiKey
        SecretaryService.apiKey = "test-key"
        defer { SecretaryService.apiKey = originalPlanningKey }
        service.tasks = [
            SecretaryTask(
                id: "running",
                title: "Existing running task",
                description: "Already in progress",
                status: .running,
                result: "half done",
                createdAt: Date()
            )
        ]

        service.feedTranscript("Discussed launch tasks.")
        service.triggerPlanning(force: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)

        XCTAssertEqual(runtime.oneShotPrompts.count, 0)
        XCTAssertEqual(service.tasks.count, 2)
        XCTAssertEqual(service.tasks.first(where: { $0.status == .pending })?.title, "Mock task")
        XCTAssertEqual(service.lastUnderstanding, "Mock understanding")
        XCTAssertTrue(capturedPrompt.contains("Current meeting/request context:"))
        XCTAssertTrue(capturedPrompt.contains("Existing task state:"))
        XCTAssertTrue(capturedPrompt.contains("[running] Existing running task"))
        XCTAssertFalse(capturedSystemPrompt.isEmpty)
        XCTAssertEqual(service.lastPlanningPrompt, capturedPrompt)
    }

    func testAgentServiceUsesRuntimeSessionFlow() {
        let runtime = MockAgentRuntime()
        let service = AgentService(runtime: runtime, workingDirectory: "/tmp")
        let expectation = expectation(description: "agent reply")
        var received = ""

        service.send(
            transcript: "Hello runtime",
            onChunk: { chunk in
                received = chunk
            },
            completion: { result in
                if case .failure(let error) = result {
                    XCTFail("Unexpected error: \(error)")
                }
                expectation.fulfill()
            }
        )

        wait(for: [expectation], timeout: 1.0)

        XCTAssertEqual(runtime.sentMessages, ["Hello runtime"])
        XCTAssertEqual(received, "Mock reply: Hello runtime")
        XCTAssertEqual(service.messages.count, 2)
        XCTAssertEqual(service.messages.last?["content"], "Mock reply: Hello runtime")
    }

    func testDetachedProcessLauncherRedirectsStdoutAndStderrToLogFile() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let logURL = tempDir.appendingPathComponent("launcher.log")
        let claudeLogURL = tempDir.appendingPathComponent("launcher.claude.jsonl")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)

        let expectation = expectation(description: "launcher completes")
        var result: Result<String, Error>?

        DetachedProcessLauncher.launch(
            executablePath: "/bin/bash",
            arguments: ["-lc", "echo launcher-stdout; echo launcher-stderr >&2"],
            workingDirectory: tempDir.path,
            logURL: logURL,
            claudeLogURL: claudeLogURL
        ) { launchResult in
            result = launchResult
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 5.0)

        if case .failure(let error) = result {
            XCTFail("Unexpected launcher failure: \(error.localizedDescription)")
        }

        let logText = try String(contentsOf: logURL, encoding: .utf8)
        let claudeLogText = try String(contentsOf: claudeLogURL, encoding: .utf8)
        let scriptURL = DetachedProcessLauncher.scriptURL(for: logURL)
        let scriptText = try String(contentsOf: scriptURL, encoding: .utf8)

        XCTAssertTrue(FileManager.default.fileExists(atPath: scriptURL.path))
        XCTAssertTrue(scriptText.contains("#!/bin/bash"))
        XCTAssertTrue(scriptText.contains("EXECUTABLE='/bin/bash'"))
        XCTAssertTrue(scriptText.contains("ARGS=("))
        XCTAssertTrue(scriptText.contains("'echo launcher-stdout; echo launcher-stderr >&2'"))
        XCTAssertTrue(scriptText.contains("echo \"[launcher] claude_log: '\(claudeLogURL.path)'\" >> '\(logURL.path)' 2>&1"))
        XCTAssertTrue(scriptText.contains("\"$EXECUTABLE\" \"${ARGS[@]}\" >> '\(claudeLogURL.path)' 2>&1"))
        XCTAssertTrue(logText.contains("[launcher] cwd:"))
        XCTAssertTrue(logText.contains("[launcher] executable: /bin/bash"))
        XCTAssertTrue(logText.contains("[launcher] claude_log: '\(claudeLogURL.path)'"))
        XCTAssertTrue(logText.contains("[launcher] argv[0]: -lc"))
        XCTAssertTrue(logText.contains("[launcher] exit_code: 0"))
        XCTAssertTrue(claudeLogText.contains("launcher-stdout"))
        XCTAssertTrue(claudeLogText.contains("launcher-stderr"))
    }

    func testDetachedProcessLauncherBuildScriptMatchesExpectedOutput() {
        let logURL = URL(fileURLWithPath: "/tmp/speakmore-launcher.log")
        let claudeLogURL = URL(fileURLWithPath: "/tmp/speakmore-launcher.claude.jsonl")
        let script = DetachedProcessLauncher.buildScript(
            executablePath: "/bin/bash",
            arguments: ["-lc", "echo launcher-stdout; echo launcher-stderr >&2"],
            workingDirectory: "/tmp",
            logURL: logURL,
            claudeLogURL: claudeLogURL
        )

        let timestampLine = script
            .split(separator: "\n")
            .first { $0.contains("[launcher] started_at:") }
            .map(String.init)
        XCTAssertNotNil(timestampLine)

        let expected = """
        #!/bin/bash
        set -u
        EXECUTABLE='/bin/bash'
        ARGS=(
          '-lc'
          'echo launcher-stdout; echo launcher-stderr >&2'
        )
        cd '/tmp'
        \(timestampLine ?? "")
        echo "[launcher] cwd: $PWD" >> '/tmp/speakmore-launcher.log' 2>&1
        echo "[launcher] executable: $EXECUTABLE" >> '/tmp/speakmore-launcher.log' 2>&1
        echo "[launcher] claude_log: '/tmp/speakmore-launcher.claude.jsonl'" >> '/tmp/speakmore-launcher.log' 2>&1
        for i in "${!ARGS[@]}"; do
          echo "[launcher] argv[$i]: ${ARGS[$i]}" >> '/tmp/speakmore-launcher.log' 2>&1
        done
        "$EXECUTABLE" "${ARGS[@]}" >> '/tmp/speakmore-launcher.claude.jsonl' 2>&1
        exit_status=$?
        echo "[launcher] exit_code: $exit_status" >> '/tmp/speakmore-launcher.log' 2>&1
        exit $exit_status
        """ + "\n"

        XCTAssertEqual(script, expected)
    }

    func testTmuxClaudeDemoScriptMatchesExpectedOutput() throws {
        let originalModel = SecretaryService.model
        SecretaryService.model = "claude-sonnet-4-6"
        defer { SecretaryService.model = originalModel }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let logURL = tempDir.appendingPathComponent("demo.log")
        let claudeLogURL = tempDir.appendingPathComponent("demo.claude.jsonl")
        let claudePath = "/Users/test/.local/bin/claude"
        let runtime = ClaudeCodeAgentRuntime(executablePath: claudePath)
        let service = SecretaryService(runtime: runtime, workingDirectory: "/workspace/project")

        let request = AgentRuntimeDetachedTaskRequest(
            systemPrompt: "You are a test assistant. Reply with exactly one short line.",
            prompt: "Say exactly: tmux claude demo ok",
            workingDirectory: "/workspace/project",
            logURL: logURL,
            claudeLogURL: claudeLogURL
        )
        let templateContext = try XCTUnwrap(runtime.detachedTaskTemplateContext(for: request))

        let renderedScript = try service.writeTmuxDemoScript(
            templateName: "secretary-tmux-claude-demo",
            replacements: [
                "EXECUTABLE": DetachedProcessLauncher.shellEscape(templateContext.executablePath),
                "WORKDIR": DetachedProcessLauncher.shellEscape(templateContext.workingDirectory),
                "SYSTEM_PROMPT": DetachedProcessLauncher.shellEscape(templateContext.systemPrompt),
                "MODEL": DetachedProcessLauncher.shellEscape(templateContext.model),
                "PROMPT": DetachedProcessLauncher.shellEscape(templateContext.prompt),
                "LOG": DetachedProcessLauncher.shellEscape(logURL.path),
                "CLAUDE_LOG": DetachedProcessLauncher.shellEscape(claudeLogURL.path),
            ],
            logURL: logURL
        )
        let scriptText = try String(contentsOf: renderedScript.url, encoding: .utf8)

        let expected = """
        #!/bin/zsh
        EXECUTABLE='\(claudePath)'
        WORKDIR='/workspace/project'
        SYSTEM_PROMPT='You are a test assistant. Reply with exactly one short line.'
        MODEL='claude-sonnet-4-6'
        PROMPT='Say exactly: tmux claude demo ok'
        echo '[demo:tmux-claude] begin' >> '\(logURL.path)' 2>&1
        echo '[demo:tmux-claude] claude_log: '\(claudeLogURL.path)'' >> '\(logURL.path)' 2>&1

        ARGS=(
          '-p'
          '--dangerously-skip-permissions'
          '--add-dir'
          "$WORKDIR"
          '--system-prompt'
          "$SYSTEM_PROMPT"
        )

        if [[ -n "$MODEL" ]]; then
          ARGS+=(
            '--model'
            "$MODEL"
          )
        fi

        ARGS+=(
          '--output-format'
          'stream-json'
          '--verbose'
          "$PROMPT"
        )
        
        # ------------ Execution -------------------
        "$EXECUTABLE" "${ARGS[@]}" >> '\(claudeLogURL.path)' 2>&1
        # ------------ Execution -------------------

        exit_status=$?
        echo "[demo:tmux-claude] exit_code: $exit_status" >> '\(logURL.path)' 2>&1
        echo '[demo:tmux-claude] dropping into interactive zsh' >> '\(logURL.path)' 2>&1
        exec /bin/zsh -i
        """ + "\n"

        XCTAssertEqual(renderedScript.text, expected)
        XCTAssertEqual(scriptText, expected)
    }

    func testTmuxClaudeTaskScriptMatchesExpectedOutput() throws {
        let originalModel = SecretaryService.model
        SecretaryService.model = "claude-sonnet-4-6"
        defer { SecretaryService.model = originalModel }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let logURL = tempDir.appendingPathComponent("task.log")
        let claudeLogURL = tempDir.appendingPathComponent("task.claude.jsonl")
        let claudePath = "/Users/test/.local/bin/claude"
        let runtime = ClaudeCodeAgentRuntime(executablePath: claudePath)
        let service = SecretaryService(runtime: runtime, workingDirectory: "/workspace/project")

        let request = AgentRuntimeDetachedTaskRequest(
            systemPrompt: "You are a task worker.",
            prompt: "Do the task.",
            workingDirectory: "/workspace/project",
            logURL: logURL,
            claudeLogURL: claudeLogURL
        )
        let templateContext = try XCTUnwrap(runtime.detachedTaskTemplateContext(for: request))

        let renderedScript = try service.writeTmuxTaskScript(
            templateName: "secretary-task-tmux-claude",
            replacements: [
                "EXECUTABLE": DetachedProcessLauncher.shellEscape(templateContext.executablePath),
                "WORKDIR": DetachedProcessLauncher.shellEscape(templateContext.workingDirectory),
                "SYSTEM_PROMPT": DetachedProcessLauncher.shellEscape(templateContext.systemPrompt),
                "MODEL": DetachedProcessLauncher.shellEscape(templateContext.model),
                "PROMPT": DetachedProcessLauncher.shellEscape(templateContext.prompt),
                "LOG": DetachedProcessLauncher.shellEscape(logURL.path),
                "CLAUDE_LOG": DetachedProcessLauncher.shellEscape(claudeLogURL.path),
            ],
            logURL: logURL
        )

        let expected = """
        #!/bin/zsh
        EXECUTABLE='\(claudePath)'
        WORKDIR='/workspace/project'
        SYSTEM_PROMPT='You are a task worker.'
        MODEL='claude-sonnet-4-6'
        PROMPT='Do the task.'
        echo '[task:tmux-claude] begin' >> '\(logURL.path)' 2>&1
        echo '[task:tmux-claude] claude_log: '\(claudeLogURL.path)'' >> '\(logURL.path)' 2>&1

        ARGS=(
          '-p'
          '--dangerously-skip-permissions'
          '--add-dir'
          "$WORKDIR"
          '--system-prompt'
          "$SYSTEM_PROMPT"
        )

        if [[ -n "$MODEL" ]]; then
          ARGS+=(
            '--model'
            "$MODEL"
          )
        fi

        ARGS+=(
          '--output-format'
          'stream-json'
          '--verbose'
          "$PROMPT"
        )
        
        # ------------ Execution -------------------
        "$EXECUTABLE" "${ARGS[@]}" >> '\(claudeLogURL.path)' 2>&1
        # ------------ Execution -------------------

        exit_status=$?
        echo "[task:tmux-claude] exit_code: $exit_status" >> '\(logURL.path)' 2>&1
        echo '[task:tmux-claude] dropping into interactive zsh' >> '\(logURL.path)' 2>&1
        exec /bin/zsh -i
        """ + "\n"

        XCTAssertEqual(renderedScript.text, expected)
    }

    func testRefreshRunningAgentRunsMarksTmuxTaskDoneFromLogs() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let logURL = tempDir.appendingPathComponent("worker.log")
        let claudeLogURL = tempDir.appendingPathComponent("worker.claude.jsonl")
        try """
        [runtime] tmux session created successfully
        [task:tmux-claude] exit_code: 0
        """.write(to: logURL, atomically: true, encoding: .utf8)
        try """
        {"type":"assistant","message":{"content":[{"type":"text","text":"Thinking"}]}}
        {"type":"result","is_error":false,"result":"Finished task result"}
        """.write(to: claudeLogURL, atomically: true, encoding: .utf8)

        let service = SecretaryService(runtime: MockAgentRuntime(), workingDirectory: tempDir.path)
        service.tasks = [
            SecretaryTask(
                id: "task-1",
                title: "Test task",
                description: "Do it",
                status: .running,
                result: nil,
                createdAt: Date()
            )
        ]
        service.agentRuns = [
            AgentRunRecord(
                id: "agent-1",
                ownerId: "task-1",
                title: "Test task",
                status: .running,
                logURL: logURL,
                startedAt: Date(),
                logText: "",
                lastLines: []
            )
        ]

        service.refreshRunningAgentRuns()

        XCTAssertEqual(service.tasks.first?.status, .done)
        XCTAssertEqual(service.tasks.first?.result, "Finished task result")
        XCTAssertEqual(service.agentRuns.first?.status, .done)
        XCTAssertTrue(service.agentRuns.first?.logText.contains("exit_code: 0") == true)
    }

    func testClaudeDetachedTaskResultParserExtractsFinalResultFromJsonStream() {
        let output = """
        [launcher] started_at: 2026-03-09T18:00:00Z
        {"type":"system","subtype":"init","session_id":"abc"}
        {"type":"assistant","message":{"id":"m1","content":[{"type":"text","text":"Thinking"}]}}
        {"type":"result","subtype":"success","is_error":false,"result":"Final answer from Claude"}
        [launcher] exit_code: 0
        """

        let parsed = ClaudeCodeAgentRuntime.parseDetachedTaskResult(from: output)

        XCTAssertEqual(parsed?.result, "Final answer from Claude")
        XCTAssertEqual(parsed?.isError, false)
    }

    func testClaudeDetachedTaskResultParserExtractsErrorResultFromJsonStream() {
        let output = """
        {"type":"result","subtype":"error","is_error":true,"result":"Claude failed to complete task"}
        """

        let parsed = ClaudeCodeAgentRuntime.parseDetachedTaskResult(from: output)

        XCTAssertEqual(parsed?.result, "Claude failed to complete task")
        XCTAssertEqual(parsed?.isError, true)
    }

    func testOpenAICompatibleTranscriptionRequestBuildsOpenAIMultipartShape() throws {
        let built = try OpenAICompatibleTranscriptionRequest.build(
            endpoint: "https://api.openai.com/v1/audio/transcriptions",
            model: "whisper-1",
            apiKey: "test-key",
            language: "en",
            fileData: Data("audio".utf8),
            filename: "audio.wav",
            mimeType: "audio/wav"
        )

        let bodyText = try XCTUnwrap(String(data: built.body, encoding: .utf8))

        XCTAssertEqual(built.flavor, .openAITranscriptions)
        XCTAssertEqual(built.request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertTrue(bodyText.contains("name=\"model\""))
        XCTAssertTrue(bodyText.contains("\r\n\r\nwhisper-1\r\n"))
        XCTAssertTrue(bodyText.contains("name=\"language\""))
        XCTAssertTrue(bodyText.contains("\r\n\r\nen\r\n"))
        XCTAssertTrue(bodyText.contains("name=\"file\"; filename=\"audio.wav\""))
        XCTAssertFalse(bodyText.contains("name=\"audio\"; filename=\"audio.wav\""))
    }

    func testOpenAICompatibleTranscriptionRequestBuildsDeepInfraMultipartShape() throws {
        let built = try OpenAICompatibleTranscriptionRequest.build(
            endpoint: "https://api.deepinfra.com/v1/inference/openai/whisper-large-v3",
            model: "openai/whisper-large-v3",
            apiKey: "test-key",
            language: "en",
            fileData: Data("audio".utf8),
            filename: "audio.wav",
            mimeType: "audio/wav"
        )

        let bodyText = try XCTUnwrap(String(data: built.body, encoding: .utf8))

        XCTAssertEqual(built.flavor, .deepInfraInference)
        XCTAssertTrue(bodyText.contains("name=\"audio\"; filename=\"audio.wav\""))
        XCTAssertFalse(bodyText.contains("name=\"file\"; filename=\"audio.wav\""))
        XCTAssertFalse(bodyText.contains("name=\"model\""))
        XCTAssertFalse(bodyText.contains("name=\"language\""))
    }

    func testOpenAICompatibleTranscriptionRequestExtractsDetailError() {
        let data = Data(#"{"detail":"Model is loading"}"#.utf8)

        XCTAssertEqual(
            OpenAICompatibleTranscriptionRequest.extractErrorMessage(from: data),
            "Model is loading"
        )
    }

    func testClaudeJSONLTranscriptParsesAssistantToolAndResultEntries() {
        let raw = """
        {"type":"assistant","message":{"content":[{"type":"text","text":"Drafted the template."},{"type":"tool_use","name":"write_file","input":{"path":"meeting.md"}}]}}
        {"type":"result","is_error":false,"result":"Saved meeting template"}
        """

        let transcript = ClaudeJSONLTranscript.parse(from: raw)

        XCTAssertEqual(transcript.entries.count, 3)
        XCTAssertEqual(transcript.entries[0].title, "Claude")
        XCTAssertEqual(transcript.entries[0].body, "Drafted the template.")
        XCTAssertEqual(transcript.entries[1].title, "Tool Use")
        XCTAssertTrue(transcript.entries[1].body.contains("write_file"))
        XCTAssertEqual(transcript.finalResult, "Saved meeting template")
    }

    func testClaudeJSONLTranscriptDeduplicatesRepeatedText() {
        let raw = """
        {"type":"assistant","message":{"content":[{"type":"text","text":"Same text"}]}}
        {"type":"assistant","message":{"content":[{"type":"text","text":"Same text"}]}}
        """

        let transcript = ClaudeJSONLTranscript.parse(from: raw)

        XCTAssertEqual(transcript.entries.count, 1)
        XCTAssertEqual(transcript.entries.first?.body, "Same text")
    }

    // MARK: - Agent Session Lifecycle

    func testNewSecretarySessionDirectoryCreatesUniqueDirectories() {
        let dir1 = DataDirectory.newSecretarySessionDirectory()
        // Ensure a small delay so timestamps differ
        Thread.sleep(forTimeInterval: 0.01)
        let dir2 = DataDirectory.newSecretarySessionDirectory()

        XCTAssertNotEqual(dir1, dir2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir1))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir2))
        XCTAssertTrue(dir1.contains("secretary-sessions"))
        XCTAssertTrue(dir2.contains("secretary-sessions"))

        // Cleanup
        try? FileManager.default.removeItem(atPath: dir1)
        try? FileManager.default.removeItem(atPath: dir2)
    }

    func testStartAgentSessionCreatesSessionAndDirectory() {
        let service = SecretaryService(runtime: MockAgentRuntime(), workingDirectory: "/tmp")

        XCTAssertNil(service.agentSession)
        XCTAssertNil(service.currentSessionDirectory)

        service.startAgentSession()

        XCTAssertNotNil(service.agentSession)
        XCTAssertNotNil(service.currentSessionDirectory)
        XCTAssertNotNil(service.agentSession?.backendSessionID)
        XCTAssertTrue(service.currentSessionDirectory?.contains("secretary-sessions") ?? false)

        // Cleanup
        if let dir = service.currentSessionDirectory {
            try? FileManager.default.removeItem(atPath: dir)
        }
    }

    func testEndAgentSessionClearsState() {
        let service = SecretaryService(runtime: MockAgentRuntime(), workingDirectory: "/tmp")
        service.startAgentSession()
        let dir = service.currentSessionDirectory

        service.endAgentSession()

        XCTAssertNil(service.agentSession)
        XCTAssertNil(service.currentSessionDirectory)

        // Cleanup
        if let dir { try? FileManager.default.removeItem(atPath: dir) }
    }

    func testStartAgentSessionIsIdempotent() {
        let service = SecretaryService(runtime: MockAgentRuntime(), workingDirectory: "/tmp")
        service.startAgentSession()
        let firstDir = service.currentSessionDirectory
        let firstSession = service.agentSession

        // Second call should not create a new session
        service.startAgentSession()

        XCTAssertEqual(service.currentSessionDirectory, firstDir)
        XCTAssertTrue(service.agentSession === firstSession)

        if let dir = firstDir { try? FileManager.default.removeItem(atPath: dir) }
    }

    func testClaudeAPIAgentRuntimeIsUnavailableWithoutConfig() {
        // Clear any existing config
        let savedEndpoint = UserDefaults.standard.string(forKey: "claudeAPIEndpoint")
        let savedToken = UserDefaults.standard.string(forKey: "claudeAPIToken")
        UserDefaults.standard.removeObject(forKey: "claudeAPIEndpoint")
        UserDefaults.standard.removeObject(forKey: "claudeAPIToken")
        defer {
            if let e = savedEndpoint { UserDefaults.standard.set(e, forKey: "claudeAPIEndpoint") }
            if let t = savedToken { UserDefaults.standard.set(t, forKey: "claudeAPIToken") }
        }

        let runtime = ClaudeAPIAgentRuntime()
        XCTAssertFalse(runtime.isAvailable)
        XCTAssertTrue(runtime.availabilityDescription.contains("not configured"))
    }
}

