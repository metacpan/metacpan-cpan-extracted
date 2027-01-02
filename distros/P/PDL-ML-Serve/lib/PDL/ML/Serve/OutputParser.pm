package PDL::ML::Serve::OutputParser;

use 5.016;
use strict;
use warnings;
use JSON::PP ();
use List::Util qw(min);

our $VERSION = '0.018';

my $JSON    = JSON::PP->new->allow_nonref->canonical;
my @SPECIAL = ('<|im_end|>', '<|im_start|>', '<|endoftext|>');

sub new {
    my ($class, %args) = @_;
    my %types;
    for my $tool (@{ $args{tools} || [] }) {
        my $f = $tool->{function} || $tool;
        $types{ $f->{name} } = ($f->{parameters} || {})->{properties} || {};
    }
    return bless {
        types  => \%types,
        tools  => scalar(keys %types),
        state  => $args{thinking} ? 'reasoning' : 'content',
        buffer => '',
        start  => 1,
        calls  => 0,
    }, $class;
}

# How much of the end of the text could be the beginning of one of the markers
sub _held {
    my ($text, @markers) = @_;
    my $held = 0;
    for my $marker (@markers) {
        for my $n (reverse 1 .. min(length($marker) - 1, length $text)) {
            next if substr($text, -$n) ne substr($marker, 0, $n);
            $held = $n if $n > $held;
            last;
        }
    }
    return $held;
}

sub add {
    my ($self, $text, $final) = @_;
    $self->{buffer} .= $text;
    my @events;
    while (1) {
        my $state  = $self->{state};
        my $end    = $state eq 'reasoning' ? '</think>'
            : $state eq 'tool'             ? '</tool_call>'
            : $self->{tools}               ? '<tool_call>'
            :                                undef;
        my @markers = ((defined $end ? $end : ()), @SPECIAL);
        my $pattern = join '|', map { quotemeta } @markers;

        if ($self->{buffer} =~ /$pattern/) {
            my ($before, $marker) = (substr($self->{buffer}, 0, $-[0]), $&);
            substr($self->{buffer}, 0, $+[0]) = '';
            if ($marker =~ /\A<\|/) {    # a control token: drop it and join the text around it
                $self->{buffer} = $before . $self->{buffer};
                next;
            }
            if ($state eq 'tool') {
                push @events, $self->_calls($before);
                @{$self}{qw(state start)} = ('content', 1);
            } else {
                $before =~ s/\s+\z//;
                push @events, $self->_text($state, $before);
                @{$self}{qw(state start)} = $state eq 'reasoning' ? ('content', 1) : ('tool', 1);
            }
            next;
        }

        if ($state eq 'tool') {
            last if !$final;
            # Cut off, or the end marker was forgotten
            my $block = $self->{buffer};
            $self->{buffer} = '';
            push @events, $self->_calls($block);
            last;
        }
        # Keep white space back too: it is dropped before a marker
        my $keep = $final ? 0 : _held($self->{buffer}, @markers);
        if (!$final && defined $end) {
            my $visible = substr($self->{buffer}, 0, length($self->{buffer}) - $keep);
            $keep += length $1 if $visible =~ /(\s+)\z/;
        }
        push @events, $self->_text($state, substr($self->{buffer}, 0, length($self->{buffer}) - $keep, ''));
        last;
    }
    return @events;
}

sub _text {
    my ($self, $state, $text) = @_;
    $text =~ s/\A\s+// if $self->{start};
    return if !length $text;
    $self->{start} = 0;
    return { $state => $text };
}

sub _calls {
    my ($self, $block) = @_;
    my @calls;
    while ($block =~ m{<function=([^>\s]+)\s*>(.*?)(?:</function>|\z)}gs) {
        my ($name, $body) = ($1, $2);
        my @args;
        # Only the line breaks next to the tags belong to the format: code keeps its indentation
        while ($body =~ m{<parameter=([^>]+)>\n?(.*?)\n?</parameter>}gs) {
            my ($key, $value) = ($1, $2);
            push @args, $JSON->encode($key) . ':' . _value($value, ($self->{types}{$name} || {})->{$key});
        }
        push @calls, [ $name, '{' . join(',', @args) . '}' ];
    }
    if (!@calls) {
        my $data = eval { $JSON->decode($block) };
        for my $call (ref $data eq 'ARRAY' ? @{$data} : $data) {
            next if ref $call ne 'HASH' || !defined $call->{name};
            my $args = $call->{arguments} // $call->{parameters} // {};
            push @calls, [ $call->{name}, ref $args ? $JSON->encode($args) : $args ];
        }
    }
    return { content => "<tool_call>$block" } if !@calls;
    return map { { tool_call => {
        index => $self->{calls}++, id => _id(), name => $_->[0], arguments => $_->[1],
    } } } @calls;
}

sub _id { return 'call_' . join '', map { ('a' .. 'z', 0 .. 9)[ rand 36 ] } 1 .. 24 }

# The JSON text for a parameter, which the model writes as plain text
sub _value {
    my ($text, $schema) = @_;
    my @schemas = ref $schema eq 'HASH' ? ($schema, map { @{ $schema->{$_} || [] } } qw(anyOf oneOf)) : ();
    my %type = map { $_ => 1 } map { ref $_ ? @{$_} : $_ } grep { defined } map { $_->{type} } @schemas;
    if (%type && !$type{string}) {
        my $plain = $text =~ s/\A\s+|\s+\z//gr;
        return lc $plain if $type{boolean} && $plain =~ /\A(?:true|false)\z/i;
        return $plain    if defined eval { $JSON->decode($plain); 1 };
    }
    return $JSON->encode($text);
}

1;

__END__

=head1 NAME

PDL::ML::Serve::OutputParser - Find thinking and tool calls in what a language model writes

=head1 SYNOPSIS

    use PDL::ML::Serve::OutputParser;

    my $parser = PDL::ML::Serve::OutputParser->new(tools => \@tools);
    for my $event ($parser->add($text)) {
        print $event->{content} if defined $event->{content};
        run($event->{tool_call}) if $event->{tool_call};
    }

=head1 DESCRIPTION

Understands the format of the Qwen models: C<< <think> >> blocks, and tool calls
in C<< <tool_call> >> blocks as XML-like parameters or as JSON. The text can
arrive in pieces of any size.

=head1 METHODS

=head2 new

=for ref

Make a parser for one answer.

=for usage

    my $parser = PDL::ML::Serve::OutputParser->new(tools => \@tools, thinking => 1);

C<tools> are the tools that the model was offered, as in the OpenAI chat API.
Their schemas decide whether a parameter is text, a number, or something else.
Without tools, tool calls are left in the text. Set C<thinking> if the answer
begins inside a C<< <think> >> block, as it does when thinking is on.

=head2 add

=for ref

Add a piece of the answer, and return what can be said about it so far.

=for usage

    my @events = $parser->add($text);
    my @events = $parser->add($text, 1);    # the last piece

Each event is a hashref with one key: C<reasoning>, C<content>, or C<tool_call>.
A tool call is a hashref with C<index>, C<id>, C<name>, and C<arguments>, which is
JSON text. It is returned when it is complete.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
