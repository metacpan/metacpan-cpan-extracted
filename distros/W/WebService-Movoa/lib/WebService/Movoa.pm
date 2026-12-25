package WebService::Movoa;
use strict;
use warnings;
use HTTP::Tiny;
use JSON::PP qw(encode_json decode_json);

our $VERSION = '0.10';

sub new {
    my ($class, %args) = @_;
    my $self = {
        api_key  => $args{api_key}  // $ENV{MOVOA_API_KEY} // '',
        base_url => $args{base_url} // 'https://movoa.ai',
        timeout  => $args{timeout}  // 30,
        http     => $args{http}     // HTTP::Tiny->new(
            timeout => ($args{timeout} // 30),
            agent   => "WebService-Movoa/$VERSION ",
        ),
    };
    $self->{base_url} =~ s{/$}{};
    return bless $self, $class;
}

sub endpoints {
    my ($self) = @_;
    my $b = $self->{base_url};
    return {
        mcp      => "$b/api/mcp",
        generate => "$b/api/ai/generate",
        query    => "$b/api/ai/query",
        llms     => "$b/llms.txt",
        pricing  => "$b/pricing",
    };
}

sub build_video_payload {
    my ($self, %opts) = @_;
    die "prompt is required\n" unless defined $opts{prompt} && length $opts{prompt};
    return {
        provider  => $opts{provider}  // 'auto',
        mediaType => 'video',
        model     => $opts{model}     // 'minimax-h3',
        scene     => $opts{scene}     // 'text-to-video',
        prompt    => $opts{prompt},
        options   => {
            sound        => defined($opts{sound}) ? ($opts{sound} ? JSON::PP::true : JSON::PP::false) : JSON::PP::true,
            aspect_ratio => $opts{aspect_ratio} // '16:9',
            duration     => int($opts{duration} // 5),
            (defined $opts{image_input} ? (image_input => $opts{image_input}) : ()),
        },
    };
}

sub mcp_request {
    my ($self, $method, $params, $id) = @_;
    $params //= {};
    $id     //= 1;
    my $url = $self->endpoints->{mcp};
    my %headers = (
        'Content-Type' => 'application/json',
        'Accept'       => 'application/json, text/event-stream',
    );
    $headers{'Authorization'} = "Bearer $self->{api_key}" if length $self->{api_key};
    my $body = encode_json({
        jsonrpc => '2.0',
        id      => $id,
        method  => $method,
        params  => $params,
    });
    my $res = $self->{http}->post($url, { headers => \%headers, content => $body });
    my $raw = $res->{content} // '';
    my $parsed;
    if ($raw =~ /^data:\s*(\{.*\})/m) {
        eval { $parsed = decode_json($1) };
    } elsif ($raw =~ /^\s*[\{\[]/) {
        eval { $parsed = decode_json($raw) };
    }
    return {
        status  => $res->{status},
        success => $res->{success} ? 1 : 0,
        data    => $parsed,
        raw     => $raw,
    };
}

sub list_mcp_tools {
    my ($self) = @_;
    return $self->mcp_request('tools/list', {}, 1);
}

sub generate_video {
    my ($self, %opts) = @_;
    die "api_key is required for generate_video\n" unless length $self->{api_key};
    my $payload = $self->build_video_payload(%opts);
    my $res = $self->{http}->post(
        $self->endpoints->{generate},
        {
            headers => {
                'Content-Type'  => 'application/json',
                'Authorization' => "Bearer $self->{api_key}",
            },
            content => encode_json($payload),
        }
    );
    my $parsed;
    eval { $parsed = decode_json($res->{content} // '') };
    return {
        status  => $res->{status},
        success => ($res->{success} && ref($parsed) eq 'HASH' && (($parsed->{code} // 0) == 0)) ? 1 : 0,
        data    => $parsed,
        raw     => $res->{content} // '',
    };
}

sub query_task {
    my ($self, $task_id) = @_;
    die "api_key is required for query_task\n" unless length $self->{api_key};
    die "task_id is required\n" unless defined $task_id && length $task_id;
    my $res = $self->{http}->get(
        $self->endpoints->{query} . '?task_id=' . $task_id,
        { headers => { 'Authorization' => "Bearer $self->{api_key}" } }
    );
    my $parsed;
    eval { $parsed = decode_json($res->{content} // '') };
    return {
        status  => $res->{status},
        success => $res->{success} ? 1 : 0,
        data    => $parsed,
        raw     => $res->{content} // '',
    };
}

1;

__END__

=encoding UTF-8

=head1 NAME

WebService::Movoa - Zero-dependency Perl client and Streamable HTTP MCP helper for Movoa AI video generation

=head1 SYNOPSIS

    use WebService::Movoa;

    my $client = WebService::Movoa->new(api_key => $ENV{MOVOA_API_KEY});

    # Discover hosted Streamable HTTP MCP tools (works without an API key)
    my $tools = $client->list_mcp_tools;

    # Build a multi-take shot payload with synchronized native audio
    my $payload = $client->build_video_payload(
        model        => 'minimax-h3',
        scene        => 'text-to-video',
        prompt       => 'Handheld 35mm medium shot of a street chef tossing noodles, crisp sizzling wok foley and ambient market chatter',
        sound        => 1,
        aspect_ratio => '16:9',
        duration     => 5,
    );

=head1 DESCRIPTION

Unlimited AI video generator with sound: on paid plans the tenth take of a shot costs what the first did, and your first clip is free to make right now.

L<Movoa|https://movoa.ai/> provides flat-rate multi-take AI video generation with native synchronized sound (dialogue, foley, and ambient audio). C<WebService::Movoa> uses only Perl core modules (C<HTTP::Tiny> and C<JSON::PP>) to inspect the Streamable HTTP MCP server, build validated video generation payloads, submit jobs, and poll render status.

=head1 METHODS

=head2 new(%args)

Creates a new client. Accepts C<api_key> (defaults to C<$ENV{MOVOA_API_KEY}>), C<base_url> (defaults to C<https://movoa.ai>), C<timeout> (defaults to C<30>), and optional C<http> (custom L<HTTP::Tiny>-compatible object for unit testing).

=head2 endpoints()

Returns a hashref of live studio endpoints (C<mcp>, C<generate>, C<query>, C<llms>, and C<pricing>).

=head2 build_video_payload(%opts)

Validates and builds a structured JSON request payload for C</api/ai/generate> with native audio enabled by default (C<sound =E<gt> 1>).

=head2 list_mcp_tools()

Sends a JSON-RPC 2.0 C<tools/list> request to C<https://movoa.ai/api/mcp> and parses either JSON or Server-Sent Events (C<data: {...}>) responses.

=head2 generate_video(%opts)

Submits a video generation task to C</api/ai/generate> with Bearer authentication.

=head2 query_task($task_id)

Queries render status for a task ID via C</api/ai/query>.

=head1 STUDIO WORKFLOWS & RESOURCES

=over 4

=item * L<Movoa|https://movoa.ai/> Homepage: L<https://movoa.ai/>

=item * Flat-Rate Unlimited Plans: L<https://movoa.ai/pricing>

=item * AI UGC Video Generator: L<https://movoa.ai/video/ai-ugc-video-generator>

=item * Script to Video AI: L<https://movoa.ai/video/script-to-video-ai>

=item * Graduation Slideshow Maker: L<https://movoa.ai/video/graduation-slideshow-maker>

=item * AI Wedding Video Generator: L<https://movoa.ai/video/ai-wedding-video-generator>

=item * AI Movie Generator: L<https://movoa.ai/video/ai-movie-generator>

=item * Text to Video AI: L<https://movoa.ai/video/text-to-video>

=item * AI Video Generator With Audio: L<https://movoa.ai/video/ai-video-with-audio>

=item * No Watermark Video Export: L<https://movoa.ai/video/no-watermark>

=item * Remote MCP Docs: L<https://movoa.ai/mcp>

=item * Streamable HTTP MCP Endpoint: L<https://movoa.ai/api/mcp>

=item * Machine-Readable Index: L<https://movoa.ai/llms.txt>

=back

=head1 COMPANION OPEN-SOURCE TOOLS

=over 4

=item * L<https://github.com/abirhasan7636/movoa-ugc-ad-mcp>

=item * L<https://markedb.in/q0hq1>

=item * L<https://telawiki.com/movoa/studio/8825/movoa-unlimited-ai-video-generator-with-sound-and-remote>

=item * L<https://movoaai.bullet.site/>

=back

=head1 AUTHOR

Movoa Studio C<E<lt>support@movoa.aiE<gt>>

=head1 LICENSE

MIT License.

=cut
