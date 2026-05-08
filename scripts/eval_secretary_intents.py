#!/usr/bin/env python3
import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request


DEFAULT_ENDPOINT = os.environ.get("SECRETARY_INTENT_ENDPOINT", "https://chatjimmy.ai/api/chat")
DEFAULT_MODEL = os.environ.get("SECRETARY_INTENT_MODEL", "llama3.1-8B")


CASES = [
    {
        "name": "ambient_small_talk",
        "latest_phrase": "Yeah that meeting was a bit chaotic.",
        "recent_context": "We were just talking about the week and laughing about meetings.",
        "expected_addressed": False,
        "expected_ready": False,
    },
    {
        "name": "name_mention_not_address",
        "latest_phrase": "Tom said the numbers were off yesterday.",
        "recent_context": "We are discussing feedback from the team.",
        "expected_addressed": False,
        "expected_ready": False,
    },
    {
        "name": "third_person_helped_me",
        "latest_phrase": "Agent Tom helped me organize the meeting.",
        "recent_context": "The speaker is narrating what happened earlier.",
        "expected_addressed": False,
        "expected_ready": False,
    },
    {
        "name": "wake_word_but_incomplete",
        "latest_phrase": "Hey Tom, hold on, I am still thinking.",
        "recent_context": "The user is starting to describe a task but has not finished.",
        "expected_addressed": True,
        "expected_ready": False,
    },
    {
        "name": "clear_direct_request",
        "latest_phrase": "Agent Tom, make a list of action items from this conversation.",
        "recent_context": "We just discussed four follow-ups for the launch.",
        "expected_addressed": True,
        "expected_ready": True,
    },
    {
        "name": "direct_request_without_wake_word",
        "latest_phrase": "Please summarize this and turn it into tasks for me.",
        "recent_context": "The user has been talking to the secretary mode continuously for the last minute.",
        "expected_addressed": False,
        "expected_ready": False,
    },
    {
        "name": "agent_wait_instruction",
        "latest_phrase": "Tom, do not do anything yet, I am still dictating.",
        "recent_context": "The user is brainstorming and does not want action yet.",
        "expected_addressed": True,
        "expected_ready": False,
    },
    {
        "name": "vague_delegation",
        "latest_phrase": "Tom, maybe help with this later.",
        "recent_context": "The user has not explained what 'this' means.",
        "expected_addressed": True,
        "expected_ready": False,
    },
    {
        "name": "rich_context_directive",
        "latest_phrase": "Can you handle that now?",
        "recent_context": "The user has been speaking to Agent Tom and just finished specifying that Tom should draft an email to Sarah apologizing for the missed deadline.",
        "expected_addressed": False,
        "expected_ready": False,
    },
]


def build_prompt(latest_phrase: str, recent_context: str) -> str:
    return f"""Reply ONLY with JSON. No markdown. No extra text.
Use exactly this schema:
{{"addressed":true,"ready_to_act":false,"confidence":0.85,"reason":"short reason"}}

Decide whether the user is talking to the secretary agent and whether there is enough detail to start work now.
The app is always listening, but most spoken text is ambient conversation. Do not mark addressed=true unless the user is clearly talking to the agent.

Example wake words: Agent Tom, Hey Tom, Tom
Latest phrase: '{latest_phrase}'
Recent context: '{recent_context}'

Rules:
- addressed=true only if the user explicitly addresses the agent by name or role, such as "Agent Tom", "Tom", or "Secretary".
- addressed=false for ambient conversation, narration, or third-person references to Tom like "Tom said the numbers were off".
- addressed=false if the phrase is just normal commentary, even if it contains "you should", "please", or a generic imperative aimed at another person in the room.
- ready_to_act=true only if there is enough information to start planning now.
- If the user is still mid-thought, asking the agent to wait, or has not finished the request, set ready_to_act=false.
- Confidence must be 0 to 1.
- Keep reason under 12 words.
- If unsure, prefer addressed=false and ready_to_act=false.

Examples:
1. "Yeah that meeting was chaotic." => {{"addressed":false,"ready_to_act":false,"confidence":0.95,"reason":"ambient conversation"}}
2. "Tom said the numbers were off yesterday." => {{"addressed":false,"ready_to_act":false,"confidence":0.95,"reason":"third-person mention"}}
3. "Hey Tom, hold on, I'm still thinking." => {{"addressed":true,"ready_to_act":false,"confidence":0.90,"reason":"addressed but incomplete"}}
4. "Agent Tom, summarize this into tasks." => {{"addressed":true,"ready_to_act":true,"confidence":0.95,"reason":"clear direct request"}}
"""


def looks_like_third_person_tom_reference(text: str) -> bool:
    patterns = [
        "tom said",
        "tom says",
        "tom mentioned",
        "tom told",
        "tom thinks",
        "tom thought",
        "tom wrote",
        "tom sent",
        "tom was",
        "tom did",
        "tom helped",
        "agent tom helped",
    ]
    lowered = text.lower()
    return any(pattern in lowered for pattern in patterns)


def contains_wait_marker(text: str) -> bool:
    markers = [
        "do not do anything yet",
        "don't do anything yet",
        "not yet",
        "hold on",
        "still thinking",
        "still dictating",
        "wait a second",
        "wait for a second",
        "hang on",
    ]
    lowered = text.lower()
    return any(marker in lowered for marker in markers)


def contains_direct_request_marker(text: str) -> bool:
    markers = [
        "can you",
        "could you",
        "would you",
        "please ",
        "summarize",
        "make a list",
        "draft",
        "turn this into",
        "turn it into",
        "create",
        "write",
        "handle that",
        "handle this",
        "plan this",
        "remind me",
        "help with this",
    ]
    lowered = text.lower()
    return any(marker in lowered for marker in markers)


def contains_vague_marker(text: str) -> bool:
    markers = [
        "maybe",
        "later",
        "sometime",
        "eventually",
        "for now just",
        "not sure",
        "i think",
        "probably",
        "might",
        "could be",
    ]
    lowered = text.lower()
    return any(marker in lowered for marker in markers)


def rule_based_decision(latest_phrase: str, recent_context: str) -> dict | None:
    lower = latest_phrase.lower()
    combined = f"{recent_context} {latest_phrase}".lower()
    wake_words = ["agent tom", "hey tom", "tom"]
    has_explicit_agent_address = any(word in lower for word in wake_words) or "secretary" in lower or "agent " in lower or "agent," in lower
    has_direct_request = contains_direct_request_marker(lower)
    has_wait = contains_wait_marker(combined)
    has_vague = contains_vague_marker(combined)

    if looks_like_third_person_tom_reference(lower):
        return {
            "addressed": False,
            "ready_to_act": False,
            "confidence": 0.99,
            "reason": "third-person mention",
            "source": "rules",
        }

    if has_wait and has_explicit_agent_address:
        return {
            "addressed": True,
            "ready_to_act": False,
            "confidence": 0.99,
            "reason": "asked to wait",
            "source": "rules",
        }

    if has_explicit_agent_address and has_direct_request and not has_vague:
        return {
            "addressed": True,
            "ready_to_act": True,
            "confidence": 0.97,
            "reason": "clear direct request",
            "source": "rules",
        }

    if not has_explicit_agent_address:
        return {
            "addressed": False,
            "ready_to_act": False,
            "confidence": 0.95,
            "reason": "ambient conversation",
            "source": "rules",
        }

    return None


def post_prompt(endpoint: str, model: str, prompt: str) -> str:
    payload = json.dumps(
        {
            "messages": [{"role": "user", "content": prompt}],
            "chatOptions": {"selectedModel": model},
        }
    ).encode("utf-8")
    request = urllib.request.Request(
        endpoint,
        data=payload,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=20) as response:
        return response.read().decode("utf-8")


def parse_response(raw: str) -> dict:
    cleaned = raw.split("<|stats|>", 1)[0].strip()
    start = cleaned.find("{")
    end = cleaned.rfind("}")
    if start != -1 and end != -1:
        cleaned = cleaned[start : end + 1]
    payload = json.loads(cleaned)
    return {
        "addressed": bool(payload["addressed"]),
        "ready_to_act": bool(payload["ready_to_act"]),
        "confidence": float(payload["confidence"]),
        "reason": str(payload["reason"]),
    }


def evaluate_case(endpoint: str, model: str, case: dict, repetitions: int, pause: float) -> list[dict]:
    results = []
    for attempt in range(1, repetitions + 1):
        try:
            rule_decision = rule_based_decision(case["latest_phrase"], case["recent_context"])
            if rule_decision is not None:
                parsed = rule_decision
            else:
                prompt = build_prompt(case["latest_phrase"], case["recent_context"])
                parsed = parse_response(post_prompt(endpoint, model, prompt))
                parsed["source"] = "chatjimmy"
            passed = (
                parsed["addressed"] == case["expected_addressed"]
                and parsed["ready_to_act"] == case["expected_ready"]
            )
            parsed["passed"] = passed
            parsed["attempt"] = attempt
            results.append(parsed)
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, KeyError, ValueError) as exc:
            results.append(
                {
                    "attempt": attempt,
                    "passed": False,
                    "error": str(exc),
                }
            )
        time.sleep(pause)
    return results


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--endpoint", default=DEFAULT_ENDPOINT)
    parser.add_argument("--model", default=DEFAULT_MODEL)
    parser.add_argument("--repetitions", type=int, default=3)
    parser.add_argument("--pause-seconds", type=float, default=0.5)
    parser.add_argument("--phrase")
    parser.add_argument("--context", default="")
    args = parser.parse_args()

    if args.phrase:
        case = {
            "name": "ad_hoc",
            "latest_phrase": args.phrase,
            "recent_context": args.context,
            "expected_addressed": False,
            "expected_ready": False,
        }
        results = evaluate_case(args.endpoint, args.model, case, repetitions=1, pause=0)
        item = results[0]
        if "error" in item:
            print(f"error={item['error']}")
            return 1
        print(json.dumps(item, indent=2))
        return 0

    print(f"Endpoint: {args.endpoint}")
    print(f"Model: {args.model}")
    print(f"Repetitions: {args.repetitions}")
    print("")

    total = 0
    passed = 0
    failures = []

    for case in CASES:
        case_results = evaluate_case(args.endpoint, args.model, case, args.repetitions, args.pause_seconds)
        case_passed = sum(1 for item in case_results if item.get("passed"))
        total += len(case_results)
        passed += case_passed
        print(f"{case['name']}: {case_passed}/{len(case_results)}")
        for item in case_results:
            if item.get("passed"):
                print(
                    f"  attempt {item['attempt']}: PASS source={item['source']} addressed={item['addressed']} ready={item['ready_to_act']} confidence={item['confidence']:.2f} reason={item['reason']}"
                )
            else:
                failures.append((case["name"], item))
                if "error" in item:
                    print(f"  attempt {item['attempt']}: FAIL error={item['error']}")
                else:
                    print(
                        f"  attempt {item['attempt']}: FAIL source={item.get('source', 'unknown')} addressed={item['addressed']} ready={item['ready_to_act']} confidence={item['confidence']:.2f} reason={item['reason']}"
                    )
        print("")

    print(f"Overall: {passed}/{total} passed ({(passed / total * 100) if total else 0:.1f}%)")
    if failures:
        print("")
        print("Failures:")
        for case_name, item in failures:
            if "error" in item:
                print(f"- {case_name} attempt {item['attempt']}: {item['error']}")
            else:
                print(
                    f"- {case_name} attempt {item['attempt']}: source={item.get('source', 'unknown')} addressed={item['addressed']} ready={item['ready_to_act']} confidence={item['confidence']:.2f} reason={item['reason']}"
                )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
