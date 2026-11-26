

body
{
    "model": "Qwen/Qwen3-8B",
    "messages": [
      {"role": "system", "content": "你是一个有用的助手"},
      {"role": "user", "content": "你好，请介绍一下你自己"},
	  { "role": "assistant",
                "content": "\n\n你好呀！我是一个由通义实验室开发的超大规模语言模型，名叫Qwen。我的设计目标是能够理解并生..." },
	 {"role": "user", "content": "那你帮我记一下，我的生日是 2026.05.22"},
	       {"role": "assistant", "content": "好的，我记下了！"},
	 {"role": "user", "content": "那当我数到 3 时，你告诉我，我的生日"},
	 	       {"role": "assistant", "content": "\n\n好的，我准备好了！数到3的时候我会告诉你..."},
	 {"role": "user", "content": "1"},

	 	       {"role": "assistant", "content": "\n\n1"},
	 {"role": "user", "content": "3"}

    ]
}






请求 URL:
POSThttps://api.siliconflow.cn/v1/chat/completions
Header:
名称	值
Authorization	Bearer sk-wqbrhkcpzfpkddnsxvylxbrifwpfqshmwxpnmwqoaiobaxfe
User-Agent	Apifox Offline Space/1.0.0 (https://apifox.com)
Content-Type	application/json
Accept	*/*
Host	api.siliconflow.cn
Accept-Encoding	gzip, deflate, br
Connection	keep-alive
Content-Length	764
Bodyapplication/json
{
    "model": "Qwen/Qwen3-8B",
    "messages": [
      {"role": "system", "content": "你是一个有用的助手"},
      {"role": "user", "content": "你好，请介绍一下你自己"},
	  { "role": "assistant",
                "content": "\n\n你好呀！我是一个由通义实验室开发的超大规模语言模型，名叫Qwen。我的设计目标是能够理解并生..." },
	 {"role": "user", "content": "那你帮我记一下，我的生日是 2026.05.22"},
	       {"role": "assistant", "content": "好的，我记下了！"},
	 {"role": "user", "content": "那当我数到 3 时，你告诉我，我的生日"},
	 	       {"role": "assistant", "content": "\n\n好的，我准备好了！数到3的时候我会告诉你..."},
 

    ]
}


