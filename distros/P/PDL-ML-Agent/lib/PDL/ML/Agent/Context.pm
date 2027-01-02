package PDL::ML::Agent::Context;

use 5.016;
use strict;
use warnings;
use JSON::PP qw(encode_json decode_json);

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    return bless {
        messages        => [],
        max_chars       => $args{max_chars} // 64000,
        transcript_path => $args{transcript_path},
    }, $class;
}

sub append {
    my ($self, $msg) = @_;
    push @{ $self->{messages} }, $msg;
    if ($self->{transcript_path}) {
        if (open my $fh, '>>:raw', $self->{transcript_path}) {
            print {$fh} encode_json($msg) . "\n";
            close $fh;
        }
    }
    $self->compact_if_needed;
    return $self;
}

sub messages { $_[0]->{messages} }

sub _approx_chars {
    my ($self) = @_;
    my $n = 0;
    for my $m (@{ $self->{messages} }) {
        $n += length($m->{content} // '');
        $n += length(encode_json($m->{tool_calls})) if ref($m->{tool_calls}) eq 'ARRAY';
    }
    return $n;
}

sub compact_if_needed {
    my ($self) = @_;
    my $msgs = $self->{messages};
    while (@$msgs > 2 && $self->_approx_chars > $self->{max_chars}) {
        # Preserve system prompt at index 0 if present
        my $drop_idx = (($msgs->[0]{role} // '') eq 'system') ? 1 : 0;
        my $dropped  = splice(@$msgs, $drop_idx, 1);
        # Never leave orphaned tool results after dropping an assistant tool_calls turn
        if (($dropped->{role} // '') eq 'assistant' && ref($dropped->{tool_calls}) eq 'ARRAY') {
            while ($drop_idx < @$msgs && ($msgs->[$drop_idx]{role} // '') eq 'tool') {
                splice(@$msgs, $drop_idx, 1);
            }
        }
    }
    return 1;
}

1;

=pod

=head1 FUNCTIONS

=head2 new

=for ref

C<new> in L<PDL::ML::Agent::Context> (PDL::ML::Agent::Context public interface).

=head2 append

=for ref

C<append> in L<PDL::ML::Agent::Context> (PDL::ML::Agent::Context public interface).

=head2 messages

=for ref

C<messages> in L<PDL::ML::Agent::Context> (PDL::ML::Agent::Context public interface).

=head2 compact_if_needed

=for ref

C<compact_if_needed> in L<PDL::ML::Agent::Context> (PDL::ML::Agent::Context public interface).

=cut
