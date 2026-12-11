package PETSGI::Target::X16;

use strict;
use warnings;
use PETSGI::BASIC::Program;
use PETSGI::Target::X16::CursorMenu ();

sub render {
    my ($description) = @_;
    if ($description->{cursor_menu}) {
        my $bytes = PETSGI::Target::X16::CursorMenu::render($description);
        die "X16 PRG exceeds 4096 bytes\n" if length($bytes) > 4096;
        return $bytes;
    }
    my $program = PETSGI::BASIC::Program->new(start => 0x0801);
    my $number = 10;
    my $emit = sub {
        $program->line($number, $_[0]);
        $number += 10;
    };
    for my $line (@{$description->{lines}}) {
        # R49 starts in uppercase/graphics mode. Emit quotes as CHR$(34).
        my @parts = split /(")/, uc($line), -1;
        my $expression = join ';', map { $_ eq '"' ? 'CHR$(34)' : qq{"$_"} } @parts;
        $emit->('PRINT ' . ($expression || '""'));
    }
    if (my $choices = $description->{menu}) {
        my $wait = $number;
        # Loader ABI: page name mailbox $1e00, result $1dff, entry $2000.
        my $action_line = $wait + 10 * (2 + @$choices);
        my @actions;
        $emit->('GET K$');
        for my $choice (@$choices) {
            my ($key, $destination, $is_back) = @$choice;
            my $condition = qq{K\$="$key"};
            $condition .= ' OR K$=CHR$(157)' if $is_back;
            unless (defined $destination) {
                $emit->(qq{IF $condition THEN END});
                next;
            }
            $emit->(qq{IF $condition THEN $action_line});
            my @bytes = unpack 'C*', "$destination\0";
            for my $offset (0 .. $#bytes) {
                push @actions, 'POKE ' . (0x1e00 + $offset) . ',' . $bytes[$offset];
            }
            push @actions, 'SYS 8192', 'IF PEEK(7679)>0 THEN LOAD "PETSGI-TMP.PRG",8', "GOTO $wait";
            $action_line = $wait + 10 * (2 + @$choices + @actions);
        }
        $emit->("GOTO $wait");
        $emit->($_) for @actions;
    }
    $emit->('END');
    my $bytes = $program->prg;
    die "X16 PRG exceeds 4096 bytes\n" if length($bytes) > 4096;
    return $bytes;
}

# Used with server-owned, already tokenized X16 BASIC PRGs.
sub prg_file {
    my ($path) = @_;
    open my $file, '<:raw', $path or die "open $path: $!\n";
    my $length = read $file, my $bytes, 4097;
    die "read $path: $!\n" unless defined $length;
    close $file or die "close $path: $!\n";
    die "expected an X16 BASIC PRG within 4096 bytes\n"
        unless $length >= 8 && $length <= 4096 && substr($bytes, 0, 2) eq "\x01\x08";
    return \$bytes;
}

1;
