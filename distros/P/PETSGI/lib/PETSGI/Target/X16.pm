package PETSGI::Target::X16;

use strict;
use warnings;
use PETSGI::BASIC::Program;
use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;
    my %self = (
        id => 'x16', name => 'Commander X16', columns => 80, rows => 60,
        basic_start => 0x0801, basic_version => 'R49', cpu => '65C02',
        default_device => 8,
    );
    return baptise \%self, $class,
        qw(id name columns rows basic_start basic_version cpu default_device);
}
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

# Transport limits include the two-byte PRG load address. Resident pages
# leave the loader intact; standalone stubs may replace it after shutdown.
sub prg_limit {
    my ($launch, $loader) = @_;
    return $loader >= 5 ? 8192 : 4096 if $launch eq 'basic';
    return $loader >= 4 ? 38657 : 4096 if $launch eq 'basic-stub';
    die "invalid X16 launch type: $launch\n";
}

# Match the loader's linked BASIC and single-SYS stub checks. This is
# structural validation, not proof that arbitrary code is safe or runnable.
sub validate_prg {
    my ($bytes, $launch, $loader) = @_;
    $launch //= 'basic';
    $loader //= 3;
    my $limit = prg_limit($launch, $loader);
    my $size = length($bytes);
    die "X16 PRG outside $launch size limit ($limit bytes)\n"
        unless $size >= 8 && $size <= $limit && substr($bytes, 0, 2) eq "\x01\x08";
    my ($offset, $previous, $lines) = (2, -1, 0);
    while ($offset + 2 <= $size) {
        my $link = unpack('v', substr($bytes, $offset, 2));
        if (!$link) {
            die "empty X16 PRG\n" unless $lines;
            if ($launch eq 'basic') {
                die "unexpected trailing PRG data\n" unless $offset+2 == $size;
            } else {
                die "invalid BASIC startup stub\n"
                    unless $lines == 1 && $offset+2 < $size && $offset+2 <= 4096;
                my $line = substr($bytes, 6, $offset-7);
                die "invalid SYS startup stub\n"
                    unless $line =~ /\A\x9e *([0-9]+) *(?:: *\x8f[^\x00]*)?\z/;
                my $entry = $1;
                die "SYS entry outside loader-supported payload\n"
                    unless $entry <= 8199 && $entry >= 0x0801+$offset
                        && $entry < 0x07ff+$size;
            }
            return 1;
        }
        my $next = $link-0x0801+2;
        die "invalid BASIC line link\n"
            unless $link < 0x9f00 && $next >= $offset+6 && $next+2 <= $size;
        my $number = unpack('v', substr($bytes, $offset+2, 2));
        die "invalid BASIC line number\n" unless $number > $previous && $number <= 63999;
        die "invalid BASIC line terminator\n"
            unless substr($bytes, $next-1, 1) eq "\0"
                && index(substr($bytes, $offset+4, $next-$offset-5), "\0") < 0;
        ($offset, $previous) = ($next, $number);
        ++$lines;
    }
    die "truncated BASIC PRG\n";
}

sub prg_file {
    my ($path, %options) = @_;
    my $launch = $options{launch} // 'basic';
    my $loader = $options{loader} // 3;
    my $limit = prg_limit($launch, $loader);
    open my $file, '<:raw', $path or die "open $path: $!\n";
    my $length = read $file, my $bytes, $limit+1;
    die "read $path: $!\n" unless defined $length;
    close $file or die "close $path: $!\n";
    validate_prg($bytes, $launch, $loader);
    return \$bytes;
}

1;
