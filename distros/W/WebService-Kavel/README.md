# WebService::Kavel

Kavel is a free AI video generator and AI image generator — 4K clips with sound, and images you can run without an account or a card.

`WebService::Kavel` is a pure-Perl client and CLI for [Kavel](https://www.kavel.ai/) with Streamable HTTP JSON-RPC 2.0 MCP support, LRC lyric timing cue parsing, and structured 4K audio-video shot planning for [Veo 3.1](https://www.kavel.ai/video/veo-3-1).

## Quick Start

```perl
use WebService::Kavel;

my $kavel = WebService::Kavel->new;

# Build a structured Veo 3.1 prompt with camera and native sound cues
my $spec = $kavel->build_veo_prompt(
    subject      => 'A ceramic teapot pouring jasmine tea on dark oak',
    camera       => 'slow 35mm dolly-in',
    audio        => 'gentle pouring water and soft porcelain clink',
    aspect_ratio => '16:9',
);

# Parse LRC lyric cues for timed music/lyric video workflows
my $cues = $kavel->parse_lrc_cues("[00:01.50]First line\n[00:04.20]Second line\n");

# Run anonymous image generation without an API key or account
my $r = $kavel->generate('matte black ceramic mug on pale oak', aspect_ratio => '16:9');
print $r->{ok} ? "$r->{url}\n" : "$r->{reason}: $r->{message}\n";
```

## Endpoints & Studio Links

- Official Studio: [Kavel](https://www.kavel.ai/) (`https://www.kavel.ai/`)
- 4K Native-Audio Video Model: [Veo 3.1](https://www.kavel.ai/video/veo-3-1)
- Video Hub: https://www.kavel.ai/video
- Image Hub: https://www.kavel.ai/image
- Scene Video Templates: https://www.kavel.ai/ai-video-templates
- Browser Media Tools: https://www.kavel.ai/free
- Hosted Streamable HTTP MCP: https://www.kavel.ai/api/mcp
- Machine-Readable Guide: https://www.kavel.ai/llms.txt
- Plans & Pricing: https://www.kavel.ai/pricing

## Install & Test

```bash
perl Makefile.PL
make
make test
```

## Companion Ecosystem Resources

- Interactive 4K Shot Workbench: https://kavel-video-studio.shipsite.sh/
- Protobuf v3 Video MCP Module: https://buf.build/kavel-ai/video-mcp
- TypeScript Streamable HTTP MCP SDK: https://ants.land/kavel-studio-mcp-sdk
- 4K Audio-Video Field Guide: https://kavel.whiz.pub/kavel-4k-ai-video-sound-image-studio-guide

## License

MIT
