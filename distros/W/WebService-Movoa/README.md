# WebService::Movoa

Unlimited AI video generator with sound: on paid plans the tenth take of a shot costs what the first did, and your first clip is free to make right now.

Zero-dependency Perl 5 client (`HTTP::Tiny` + `JSON::PP`) and Streamable HTTP MCP discovery helper for [Movoa](https://movoa.ai/).

## Quickstart

```perl
use WebService::Movoa;

my $client = WebService::Movoa->new(api_key => $ENV{MOVOA_API_KEY});
my $tools  = $client->list_mcp_tools;
my $body   = $client->build_video_payload(
    model  => 'minimax-h3',
    prompt => 'Close-up of espresso pouring into a ceramic cup with warm cafe ambience',
    sound  => 1,
);
```

## Links

- Homepage: https://movoa.ai/
- Pricing: https://movoa.ai/pricing
- Remote MCP Docs: https://movoa.ai/mcp
- Streamable HTTP MCP Endpoint: https://movoa.ai/api/mcp
- Machine-Readable Index: https://movoa.ai/llms.txt
- Open-Source UGC Ad MCP Server: https://github.com/abirhasan7636/movoa-ugc-ad-mcp
