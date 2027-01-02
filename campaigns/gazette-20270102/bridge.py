"""Restrict the bridge to plain text and function calls. No extra inference or tool execution."""
import json

def encode(req):
    items=[]
    for msg in req["messages"]:
        role=msg["role"]
        if role=="tool":
            items.append(dict(type="function_call_output",call_id=msg["tool_call_id"],output=msg["content"]))
        elif role in ("assistant","system","user"):
            if msg.get("content"):
                items.append(dict(role=role,content=msg["content"]))
            for tool in msg.get("tool_calls",[]):
                f=tool["function"]
                items.append(dict(type="function_call",call_id=tool["id"],name=f["name"],arguments=f["arguments"]))
        else:
            raise ValueError("unexpected role")
    tools=[dict(t["function"],type="function",strict=False) for t in req.get("tools",[])]
    obj=dict(model=req["model"],input=items,tools=tools,reasoning={"effort":req["reasoning_effort"]},
             max_output_tokens=req["max_completion_tokens"],store=False,service_tier="default")
    return json.dumps(obj,ensure_ascii=False,separators=(",",":")).encode()

def usage(res):
    u=res["usage"]
    return dict(prompt_tokens=u["input_tokens"],completion_tokens=u["output_tokens"],total_tokens=u["total_tokens"],
                prompt_tokens_details=u["input_tokens_details"],completion_tokens_details=u["output_tokens_details"])

def decode(res):
    calls=[]
    texts=[]
    for item in res["output"]:
        if item["type"]=="function_call":
            calls.append(dict(type="function",id=item["call_id"],
                              function=dict(name=item["name"],arguments=item["arguments"])))
        elif item["type"]=="message":
            for part in item["content"]:
                if part["type"]!="output_text": raise ValueError("refused")
                texts.append(part["text"])
        elif item["type"]!="reasoning": raise ValueError("unsupported")
    msg=dict(role="assistant",content="\n".join(texts))
    if calls: msg["tool_calls"]=calls
    stop=("tool_calls" if calls else "stop") if res["status"]=="completed" else "length"
    return json.dumps(dict(id=res["id"],model=res["model"],usage=usage(res),
                     choices=[dict(index=0,finish_reason=stop,message=msg)])).encode()
