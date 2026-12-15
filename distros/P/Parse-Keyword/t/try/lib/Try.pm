package Try;
use strict;
use warnings;

use Parse::Keyword { try => \&try_parser };
use Exporter 'import';

our @EXPORT = ('try');

sub try {
    my ($try, $catch, $finally) = @_;

    my $old_error = $@;
    local $@;
    my $error;
    my @result;
    my $wantarray = wantarray;
    my $fail = !eval {
        $@ = $old_error;
        if ($wantarray) {
            @result = $try->();
        }
        elsif (defined $wantarray) {
            $result[0] = $try->();
        }
        else {
            $try->();
        }
        1;
    };
    $error = $@;
    if ($fail) {
        if ($catch) {
            eval {
                $@ = $old_error;
                for ($error) {
                    if ($wantarray) {
                        @result = $catch->($error);
                    }
                    elsif (defined $wantarray) {
                        $result[0] = $catch->($error);
                    }
                    else {
                        $catch->($error);
                    }
                }
                1;
            } or do {
                my $catch_error = $@;
                if ($finally) {
                    $finally->($error);
                }
                die $catch_error;
            };
        }
    }
    if ($finally) {
        $finally->($fail ? $error : ());
    }
    return $wantarray ? @result : $result[0];
}

sub try_parser {
    my ($try, $catch, $finally);

    lex_read_space;

    die "syntax error" unless lex_peek eq '{';
    $try = parse_block;

    lex_read_space;

    if (lex_peek(6) =~ /^catch\b/) {
        lex_read(5);
        lex_read_space;
        die "syntax error" unless lex_peek eq '{';
        $catch = parse_block;
    }

    lex_read_space;

    if (lex_peek(8) =~ /^finally\b/) {
        lex_read(7);
        lex_read_space;
        die "syntax error" unless lex_peek eq '{';
        $finally = parse_block;
    }

    return (sub { ($try, $catch, $finally) }, 1);
}

1;
