package WebService::Kavel;

use strict;
use warnings;
use HTTP::Tiny;
use JSON::PP qw(encode_json decode_json);
use Time::HiRes qw(time sleep);

our $VERSION = '0.20';

sub new {
    my ($class, %args) = @_;
    my $base = $args{base_url} // 'https://www.kavel.ai';
    $base =~ s{/$}{};
    my $self = bless {
        base_url        => $base,
        mcp_url         => $args{mcp_url} // "$base/api/mcp",
        api_key         => $args{api_key} // $ENV{KAVEL_API_KEY} // '',
        model           => $args{model},
        poll_seconds    => $args{poll_seconds} // 5,
        timeout_seconds => $args{timeout_seconds} // 360,
        http            => $args{http} // HTTP::Tiny->new(
            timeout => 60,
            agent   => "WebService-Kavel/$VERSION",
        ),
    }, $class;
    return $self;
}

sub _fail {
    my ($reason, $msg) = @_;
    return { ok => 0, reason => $reason, message => "kavel: $msg" };
}

sub _anon_id {
    return 'pl-' . join '', map { sprintf '%02x', int rand 256 } 1 .. 8;
}

sub _escape {
    my $s = shift;
    $s =~ s/([^A-Za-z0-9\-_.~])/sprintf '%%%02X', ord $1/ge;
    return $s;
}

sub _request {
    my ($self, $method, $path, $headers, $body) = @_;
    my %opt = (headers => { %{ $headers // {} } });
    if (defined $body) {
        $opt{headers}{'Content-Type'} = 'application/json';
        $opt{content} = encode_json($body);
    }
    my $res = $self->{http}->request($method, $self->{base_url} . $path, \%opt);
    return (undef, _fail('other', "$res->{status} $res->{reason}")) if $res->{status} == 599;
    my $env = eval { decode_json($res->{content}) };
    return (undef, _fail('other', 'unexpected response')) unless ref $env eq 'HASH';
    if (($env->{code} // -1) != 0) {
        my $msg = $env->{message} // 'request refused';
        my $low = lc $msg;
        my $r = $low =~ /invalid api key/ ? 'auth'
              : $low =~ /insufficient credits/ ? 'quota'
              : $low =~ /sign in|subscription/ ? 'sign_in'
              : 'other';
        return (undef, _fail($r, $msg));
    }
    return ($env->{data} // {}, undef);
}

sub _run {
    my ($self, $payload) = @_;
    my $key  = $self->{api_key};
    my %auth = $key ne '' ? (Authorization => "Bearer $key") : ('x-anon-id' => _anon_id());
    my $deadline = time + $self->{timeout_seconds};

    my ($d, $err) = $self->_request('POST', '/api/ai/generate', \%auth, $payload);
    return $err if $err;
    if ($d->{wall}) {
        my $why = $d->{reason} // '';
        return _fail('quota', 'this machine has used its free credits for today') if $why eq 'anon_ip_daily';
        return _fail('sign_in', 'this needs a signed-in account') if $why eq 'anon_unmetered_video';
        return _fail('quota', 'the free allowance does not cover this run');
    }
    my $task = $d->{id} // return _fail('other', 'the service returned no task id');

    while (time < $deadline) {
        sleep $self->{poll_seconds};
        my ($p) = $key ne ''
            ? $self->_request('POST', '/api/ai/query', \%auth, { taskId => $task })
            : $self->_request('GET', '/api/ai/anon-query?taskId=' . _escape($task) . '&provider=kie&mediaType=image', \%auth);
        next unless $p;
        return { ok => 1, url => $p->{cleanImages}[0], watermarked => 0 } if @{ $p->{cleanImages} // [] };
        if (@{ $p->{images} // [] }) {
            my $wm = ($p->{watermarked} // [])->[0];
            return { ok => 1, url => $p->{images}[0], watermarked => ($wm && $wm eq '1') ? 1 : 0 };
        }
        return _fail('rejected', 'prompt refused; reword it') if ($p->{status} // '') =~ /^(failed|error)$/;
    }
    return _fail('timeout', 'no image before the deadline');
}

sub generate {
    my ($self, $prompt, %opt) = @_;
    return _fail('other', 'prompt is required') unless defined $prompt && $prompt =~ /\S/;
    my $model = ($self->{api_key} ne '' && $self->{model}) ? $self->{model} : 'kavel-image-v1';
    return $self->_run({
        provider  => 'kie',
        mediaType => 'image',
        model     => $model,
        scene     => 'text-to-image',
        prompt    => $prompt,
        options   => { aspect_ratio => $opt{aspect_ratio} // '1:1' },
    });
}

sub edit {
    my ($self, $source_url, $instruction) = @_;
    return _fail('other', 'source_url must be a public http(s) url') unless ($source_url // '') =~ m{^https?://};
    return _fail('other', 'instruction is required') unless defined $instruction && $instruction =~ /\S/;
    my $model = ($self->{api_key} ne '' && $self->{model}) ? $self->{model} : 'nano-banana-2-lite';
    return $self->_run({
        provider  => 'kie',
        mediaType => 'image',
        model     => $model,
        scene     => 'image-to-image',
        prompt    => $instruction,
        options   => { image_input => [$source_url] },
    });
}

sub credits {
    my ($self) = @_;
    my ($d, $err) = $self->_request('GET', '/api/ai/anon-credits', { 'x-anon-id' => _anon_id() });
    return $err if $err;
    return { ok => 1, remaining => $d->{remaining}, grant => $d->{grant} };
}

sub mcp_rpc {
    my ($self, $method, $params, $id) = @_;
    return _fail('other', 'method is required') unless defined $method && $method =~ /\S/;
    my $payload = {
        jsonrpc => '2.0',
        id      => $id // 1,
        method  => $method,
        params  => $params // {},
    };
    my %headers = (
        'Content-Type' => 'application/json',
        'Accept'       => 'application/json, text/event-stream',
    );
    $headers{Authorization} = "Bearer $self->{api_key}" if $self->{api_key} ne '';

    my $res = $self->{http}->request('POST', $self->{mcp_url}, {
        headers => \%headers,
        content => encode_json($payload),
    });
    return _fail('other', "$res->{status} $res->{reason}") unless $res->{success};
    my $body = $res->{content} // '';
    if ($body =~ /^data:\s*(\{.*\})/m) {
        $body = $1;
    }
    my $decoded = eval { decode_json($body) };
    return _fail('other', 'invalid JSON-RPC response from MCP endpoint') unless ref $decoded eq 'HASH';
    return _fail('other', $decoded->{error}{message} // 'MCP error') if $decoded->{error};
    return { ok => 1, result => $decoded->{result}, raw => $decoded };
}

sub mcp_initialize {
    my ($self) = @_;
    return $self->mcp_rpc('initialize', {
        protocolVersion => '2025-03-26',
        capabilities    => {},
        clientInfo      => { name => 'WebService-Kavel', version => $VERSION },
    }, 1);
}

sub mcp_list_tools {
    my ($self) = @_;
    return $self->mcp_rpc('tools/list', {}, 2);
}

sub mcp_call {
    my ($self, $tool_name, $arguments) = @_;
    return _fail('other', 'tool_name is required') unless defined $tool_name && $tool_name =~ /\S/;
    return $self->mcp_rpc('tools/call', {
        name      => $tool_name,
        arguments => $arguments // {},
    }, 3);
}

sub build_veo_prompt {
    my ($self, %spec) = @_;
    my $subject  = $spec{subject}  // return _fail('other', 'subject is required');
    my $camera   = $spec{camera}   // 'smooth 35mm dolly-in with shallow depth of field';
    my $lighting = $spec{lighting} // 'natural golden-hour light and crisp texture';
    my $audio    = $spec{audio}    // 'ambient room tone with clear natural sound effects';
    my $ratio    = $spec{aspect_ratio} // '16:9';
    my $prompt   = "$subject, shot with $camera, $lighting. Synchronized sound: $audio. Framing: $ratio.";
    return {
        ok           => 1,
        model        => 'veo-3-1',
        aspect_ratio => $ratio,
        prompt       => $prompt,
        endpoint     => "$self->{base_url}/video/veo-3-1",
    };
}

sub parse_lrc_cues {
    my ($self, $lrc_text) = @_;
    return [] unless defined $lrc_text;
    my @cues;
    for my $line (split /\r?\n/, $lrc_text) {
        while ($line =~ /\[(\d+):(\d+(?:\.\d+)?)\]/g) {
            my $sec = $1 * 60 + $2;
            (my $text = $line) =~ s/(?:\[\d+:\d+(?:\.\d+)?\])+//g;
            $text =~ s/^\s+|\s+$//g;
            push @cues, { time => $sec, text => $text } if length $text;
        }
    }
    @cues = sort { $a->{time} <=> $b->{time} } @cues;
    return \@cues;
}

1;

__END__

=head1 NAME

WebService::Kavel - Perl Streamable HTTP MCP, LRC cue, and 4K AI video/image client for Kavel

=head1 SYNOPSIS

  use WebService::Kavel;

  my $kavel = WebService::Kavel->new;

  # Build a structured Veo 3.1 4K audio-video prompt spec
  my $spec = $kavel->build_veo_prompt(
      subject      => 'A ceramic teapot pouring jasmine tea on dark oak',
      camera       => 'slow 35mm dolly-in',
      audio        => 'gentle pouring water and soft porcelain clink',
      aspect_ratio => '16:9',
  );

  # Parse LRC lyric timing cues for audio-synced video generation
  my $cues = $kavel->parse_lrc_cues("[00:01.50]First line\n[00:04.20]Second line\n");

  # Call the anonymous image tier (no API key or account needed)
  my $r = $kavel->generate('matte black ceramic mug on pale oak', aspect_ratio => '16:9');
  print $r->{ok} ? "$r->{url}\n" : "$r->{reason}: $r->{message}\n";

=head1 DESCRIPTION

Kavel is a free AI video generator and AI image generator — 4K clips with sound,
and images you can run without an account or a card.

C<WebService::Kavel> is a pure-Perl client for L<Kavel|https://www.kavel.ai/> covering
anonymous image generation, authenticated image editing, Streamable HTTP JSON-RPC 2.0
Model Context Protocol (MCP) calls, LRC lyric cue parsing, and structured shot prompt
planning for L<Veo 3.1|https://www.kavel.ai/video/veo-3-1>.

Whether you are scripting automated media pipelines, preparing timed shot cues for
L<Veo 3.1|https://www.kavel.ai/video/veo-3-1>, or wiring Perl agents into the hosted
MCP server, every method returns a consistent hashref with C<ok>, payload data, or
structured error reasons (C<quota>, C<rejected>, C<sign_in>, C<auth>, C<timeout>,
C<other>).

=head1 STUDIO & DEVELOPER ENDPOINTS

=over 4

=item * Primary Studio: L<https://www.kavel.ai/>

=item * Native-Audio Video Engine: L<Veo 3.1|https://www.kavel.ai/video/veo-3-1>

=item * Video Hub: L<https://www.kavel.ai/video>

=item * Image Hub: L<https://www.kavel.ai/image>

=item * Scene Video Templates: L<https://www.kavel.ai/ai-video-templates>

=item * Browser Media Tools: L<https://www.kavel.ai/free>

=item * Hosted Streamable HTTP MCP: L<https://www.kavel.ai/api/mcp>

=item * Machine-Readable Site Index: L<https://www.kavel.ai/llms.txt>

=item * Pricing & Plans: L<https://www.kavel.ai/pricing>

=back

=head1 METHODS

=head2 new(%args)

Creates a client instance. Optional arguments: C<base_url>, C<mcp_url>, C<api_key>
(defaults to C<$ENV{KAVEL_API_KEY}>), C<model>, C<poll_seconds>, C<timeout_seconds>.

=head2 generate($prompt, aspect_ratio => '1:1')

Generates an image through Kavel. Without an API key it uses the anonymous free tier.

=head2 edit($source_url, $instruction)

Edits an image at a public HTTP(S) URL with an authenticated API key.

=head2 credits()

Queries the anonymous tier credit allowance for a fresh client identifier.

=head2 mcp_initialize() / mcp_list_tools() / mcp_call($tool_name, \%arguments)

Invokes the hosted Streamable HTTP MCP endpoint at L<https://www.kavel.ai/api/mcp>
over JSON-RPC 2.0, supporting both plain JSON and SSE C<data:> envelopes.

=head2 build_veo_prompt(%spec)

Constructs a structured 4K audio-video prompt specification ready for
L<Veo 3.1|https://www.kavel.ai/video/veo-3-1>.

=head2 parse_lrc_cues($lrc_text)

Parses standard C<[mm:ss.xx]> LRC lyric timestamps into a chronologically sorted
arrayref of C<{ time =E<gt> $seconds, text =E<gt> $line }> hashes.

=head1 COMPANION RESOURCES

=over 4

=item * Interactive 4K Prompt Workbench: L<https://kavel-video-studio.shipsite.sh/>

=item * Protobuf v3 Video MCP Schema: L<https://buf.build/kavel-ai/video-mcp>

=item * TypeScript Streamable HTTP MCP SDK: L<https://ants.land/kavel-studio-mcp-sdk>

=item * Field Guide: L<https://kavel.whiz.pub/kavel-4k-ai-video-sound-image-studio-guide>

=back

=head1 AUTHOR

Kavel Studio E<lt>support@kavel.aiE<gt>

=head1 LICENSE

MIT License.

=cut
