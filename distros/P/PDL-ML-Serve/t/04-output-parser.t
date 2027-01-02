use strict;
use warnings;
use Test::More;
use JSON::PP qw(decode_json);
use PDL::ML::Serve::OutputParser;

my @tools = ({ type => 'function', function => { name => 'edit', parameters => { type => 'object', properties => {
    path => { type => 'string' }, old => { type => 'string' }, count => { type => 'integer' },
    all => { type => 'boolean' }, list => { type => 'array' }, maybe => { anyOf => [ { type => 'integer' }, { type => 'null' } ] },
} } } });

# The same text must give the same result however it is cut up
sub parse {
    my ($text, $size, %args) = @_;
    my $parser = PDL::ML::Serve::OutputParser->new(%args);
    my %r = (content => '', reasoning => '', calls => []);
    my @pieces = $text =~ /.{1,$size}/gs;
    for my $i (0 .. $#pieces) {
        for my $event ($parser->add($pieces[$i], $i == $#pieces)) {
            if ($event->{tool_call}) { push @{ $r{calls} }, $event->{tool_call}; next }
            my ($kind) = keys %{$event};
            $r{$kind} .= $event->{$kind};
        }
    }
    return \%r;
}

my $call = "I will edit it.\n\n<tool_call>\n<function=edit>\n<parameter=path>\na.pl\n</parameter>\n<parameter=old>\n    if (\$x < 1) {\n\n    }\n</parameter>\n"
    . "<parameter=count>\n3\n</parameter>\n<parameter=all>\nTrue\n</parameter>\n<parameter=list>\n[1, \"b\"]\n</parameter>\n<parameter=maybe>\nnull\n</parameter>\n</function>\n</tool_call><|im_end|>";

for my $size (1, 2, 3, 7, 50, 10_000) {
    my $r = parse($call, $size, tools => \@tools);
    is($r->{content}, 'I will edit it.', "text before the call, pieces of $size");
    is(scalar @{ $r->{calls} }, 1, 'one call');
    is($r->{calls}[0]{name}, 'edit', 'its name');
    is_deeply(decode_json($r->{calls}[0]{arguments}),
        { path => 'a.pl', old => "    if (\$x < 1) {\n\n    }", count => 3, all => JSON::PP::true, list => [ 1, 'b' ], maybe => undef },
        'its arguments, with types and indentation');
    like($r->{calls}[0]{arguments}, qr/\A\{"path":.*"old":.*"count":3,/s, 'in the order they were written');

    $r = parse("Let me see.\n</think>\n\nThe answer < 5 is <b>4</b>.<|im_end|>", $size, thinking => 1);
    is($r->{reasoning}, 'Let me see.', 'thinking');
    is($r->{content}, 'The answer < 5 is <b>4</b>.', 'and the answer');
}

my $two = '<tool_call><function=edit><parameter=path>a</parameter></function></tool_call>' x 2;
is_deeply([ map { $_->{index} } @{ parse($two, 5, tools => \@tools)->{calls} } ], [ 0, 1 ], 'two calls are numbered');
isnt(parse($two, 5, tools => \@tools)->{calls}[0]{id}, parse($two, 5, tools => \@tools)->{calls}[1]{id}, 'and have different IDs');

is(parse('<tool_call>{"name":"edit","arguments":{"path":"a"}}</tool_call>', 4, tools => \@tools)->{calls}[0]{arguments}, '{"path":"a"}', 'a call as JSON');
is(parse('<tool_call>nonsense</tool_call>', 4, tools => \@tools)->{content}, '<tool_call>nonsense', 'an unreadable call is shown as text');
is(scalar @{ parse("<tool_call>\n<function=edit>\n<parameter=path>\na\n</parameter>\n</function>", 4, tools => \@tools)->{calls} }, 1, 'a missing end marker');
is(parse('Write <tool_call> like this.', 3)->{content}, 'Write <tool_call> like this.', 'without tools it is only text');
is(parse("line 1\n\n", 2, tools => \@tools)->{content}, "line 1\n\n", 'white space at the end is kept');

done_testing;
