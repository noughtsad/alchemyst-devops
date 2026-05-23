import os
import re
from typing import Any, Dict, List

from iii import InitOptions, Logger, register_worker
from transformers import AutoModelForCausalLM, AutoTokenizer

iii = register_worker(
    os.environ.get("III_URL", "ws://localhost:49134"),
    InitOptions(worker_name="inference-worker"),
)
logger = Logger()

# 1. Install dependencies
# pip install transformers accelerate gguf torch


model_id = "Qwen/Qwen3-0.6B-GGUF"
gguf_file = "Qwen3-0.6B-Q8_0.gguf"

# 2. Load tokenizer and model from the GGUF file
tokenizer = AutoTokenizer.from_pretrained(model_id, gguf_file=gguf_file)
model = AutoModelForCausalLM.from_pretrained(model_id, gguf_file=gguf_file)


def clean_response(text: str) -> str:
    # Strip complete <think>...</think> blocks
    text = re.sub(r"<think>.*?</think>", "", text, flags=re.DOTALL)
    # Strip unclosed <think> blocks (model was truncated mid-reasoning)
    text = re.sub(r"<think>.*", "", text, flags=re.DOTALL)
    text = text.strip()

    # Remove common "thinking out loud" lead-ins if the model emits them.
    while True:
        updated = re.sub(
            r"^(?:Okay|First|Hmm|Let me|I should|I need to|I remember|But wait|So)\b.*?(?:\n\n|(?<=[.!?])\s+)",
            "",
            text,
            count=1,
            flags=re.DOTALL,
        ).strip()
        if updated == text:
            break
        text = updated

    return text.strip()

# 3. Run inference
def run_inference_handler(payload: Dict[str, str | List[Dict[str, Any]]]) -> Dict[str, Any]:
    messages = payload.get("messages", [])
    if not messages:
        return "No messages were provided."

    system_message = {
        "role": "system",
        "content": (
            "You are a helpful assistant. Answer the user directly in 2 to 4 sentences. "
            "Start with the answer itself, not commentary about your process. "
            "Do not output <think> tags, hidden reasoning, or phrases like "
            "'I should', 'let me', 'I remember', 'but wait', or similar internal narration. "
            "Return only the final answer."
        ),
    }
    if not messages or messages[0].get("role") != "system":
        messages = [system_message, *messages]

    text = tokenizer.apply_chat_template(messages, tokenize=False, add_generation_prompt=True)
    inputs = tokenizer(text, return_tensors="pt").to(model.device)

    output = model.generate(
        **inputs,
        max_new_tokens=512,
        eos_token_id=tokenizer.eos_token_id,
        pad_token_id=tokenizer.eos_token_id,
        do_sample=False,
        repetition_penalty=1.08,
    )
    generated_tokens = output[0][inputs["input_ids"].shape[-1]:]
    result = clean_response(tokenizer.decode(generated_tokens, skip_special_tokens=True))

    print(result, flush=True)

    # running_inference = iii.trigger(
    #     {
    #         "function_id": "inference::get",
    #         "payload": {"scope": "math", "key": "running_inference"},
    #     }
    # )
    # new_result = payload | {"messages": payload["messages"] + (running_inference or [])}
    # iii.trigger(
    #     {
    #         "function_id": "inference::set",
    #         "payload": {"scope": "math", "key": "running_inference", "value": new_result},
    #     }
    # )
    # result["running_inference"] = new_result
    return result

# def add_handler(payload: dict) -> dict:
#     a = payload.get("a", 0)
#     b = payload.get("b", 0)
#     logger.info(f"math::add called in Python with a={a}, b={b}")
#     result = {"c": a + b}

#     # --- Uncomment after: iii worker add iii-state ---
#     running_total = iii.trigger(
#         {
#             "function_id": "state::get",
#             "payload": {"scope": "math", "key": "running_total"},
#         }
#     )
#     new_total = (running_total or 0) + result["c"]
#     iii.trigger(
#         {
#             "function_id": "state::set",
#             "payload": {"scope": "math", "key": "running_total", "value": new_total},
#         }
#     )
#     result["running_total"] = new_total

#     return result


# iii.register_function("math::add", add_handler)
iii.register_function("inference::run_inference", run_inference_handler)

print("Inference worker started - listening for calls")
