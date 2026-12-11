use v5.44;
use utf8;
use experimental qw(class defer signature_named_parameters);

# The command `precure` (script/precure, #46): the subcommands, each a method of its own. `run` takes the
# arguments and gives the exit status, so that the tests call it without a process of their own.
class Acme::PrettyCure::CLI;

use Encode       qw(encode_utf8 decode_utf8);
use Getopt::Long ();
use Time::Piece  ();
use Acme::PrettyCure;
use Acme::PrettyCure::Image::Terminal
    ;    # its protocols, for --protocol (without Imager: it is loaded later)

# For `image` in the tests: the HTTP and the cache of Acme::PrettyCure::Image.
field $http      :param = undef;
field $cache_dir :param = undef;

# The subcommands: the arguments they take, and what they do, for `help`.
my @COMMANDS = (
    [ now       => '[--on YYYY-MM-DD]', 'the girls of the series on air (on the day)' ],
    [ works     => '',                  'the TV series, in the order they were on air' ],
    [ girls     => '[TEAM]',            'the girls of a series or a team (First)' ],
    [ transform => '[TEAM]',            'the girls of the team transform' ],
    [ move      => '[TEAM]',            'they transform, and do their first finishing move' ],
    [ allstar   => '',                  'every girl of the TV series transforms' ],
    [ image => 'GIRL [--protocol P] [--width N]', 'her image in the terminal (CureBlack, ...)' ],
    [ help  => '',                                'this' ],
);
my %COMMAND = map { $_->[0] => 1 } @COMMANDS;

# An error of the user (a command, an option or an argument): the usage, and the status 2.
my sub usage_error ($message) { die { usage => $message } }

# Reads the options of @$args (Getopt::Long). The global ones (`require_order`) stop at the subcommand,
# whose options are its own; those of a subcommand (`permute`) are anywhere among its arguments
# (image CureBlack --width 20).
my sub options ($order, $args, @spec) {
    my $saved = Getopt::Long::Configure($order, qw(no_auto_abbrev no_ignore_case));
    defer { Getopt::Long::Configure($saved) }
    my @warnings;
    local $SIG{__WARN__} = sub ($w) { push @warnings, $w };
    Getopt::Long::GetOptionsFromArray($args, @spec)
        or usage_error(join('', @warnings) || 'bad options');
}

my sub out (@lines) {
    print encode_utf8("$_\n") for @lines;
}

# A girl a line: her name, and her name as Pretty Cure.
my sub names (@girls) {
    out(map { join "\t", $_->human_name, $_->precure_name } @girls);
}

my sub usage {
    my $width = (sort { $b <=> $a } map { length "$_->[0] $_->[1]" } @COMMANDS)[0];
    return join '', "Usage: precure [--lang ja|en] COMMAND [ARGS]\n\n",
        map { sprintf "  %-*s  %s\n", $width, "$_->[0] $_->[1]", $_->[2] } @COMMANDS;
}

method run (@argv) {
    my @args   = map { decode_utf8($_) } @argv;
    my $status = eval {
        my ($lang, $help, $version);
        options(
            require_order => \@args,
            'lang=s'      => \$lang,
            'help|h'      => \$help,
            'version|v'   => \$version
        );
        if ($version) {
            out("precure (Acme::PrettyCure) $Acme::PrettyCure::VERSION");
            return 0;
        }
        local $Acme::PrettyCure::I18N::LANG = $Acme::PrettyCure::I18N::LANG;
        if (defined $lang) {
            my @langs = Acme::PrettyCure::I18N->languages;
            usage_error("--lang takes @langs: $lang") unless grep { $_ eq $lang } @langs;
            Acme::PrettyCure->lang($lang);
        }

        # --help: the usage, whatever comes after it (precure --help girls).
        @args = () if $help;
        my $command = $help ? 'help' : shift(@args) // 'help';
        usage_error("unknown command: $command") unless $COMMAND{$command};
        $self->$command(@args);
        return 0;
    };
    return $status if defined $status;

    my $error = $@;
    if (ref $error eq 'HASH') {
        print STDERR encode_utf8("precure: $error->{usage}\n" =~ s/\n+\z/\n/r);
        print STDERR encode_utf8(usage());
        return 2;
    }

    print STDERR encode_utf8("precure: $error");
    return 1;
}

# The arguments of a command, but none after them.
my sub no_more ($command, @args) {
    usage_error("$command takes no more arguments: @args") if @args;
}

# The team of girls/transform/move: the one argument, or First.
my sub team ($command, @args) {
    options(permute => \@args);    # no options: an option here is an error, not the name of a team
    my ($team, @more) = @args;
    no_more($command => @more);
    return Acme::PrettyCure->girls($team);
}

method help (@args) {
    no_more(help => @args);
    print encode_utf8(usage());
}

method now (@args) {
    my $on;
    options(permute => \@args, 'on=s' => \$on);
    no_more(now => @args);
    if (defined $on) {

        # strptime takes 2010-02-30 as 2010-03-02: the day must come back as it was given.
        my $day =
            $on =~ /\A\d{4}-\d{2}-\d{2}\z/a && eval { Time::Piece->strptime($on, '%Y-%m-%d') };
        usage_error("--on takes a day of YYYY-MM-DD: $on") unless $day && $day->ymd eq $on;
    }
    my @girls = Acme::PrettyCure->now(on => $on)
        or die "no series on air on " . ($on // 'today') . "\n";
    names(@girls);
}

method works (@args) {
    no_more(works => @args);
    out(map { join "\t", $_->name, $_->title } Acme::PrettyCure->works);
}

method girls (@args) {
    names(team(girls => @args));
}

method transform (@args) {
    my ($leader, @buddies) = team(transform => @args);
    $leader->transform(@buddies);
}

method move (@args) {
    my ($leader, @buddies) = team(move => @args);
    $leader->transform(@buddies);
    $leader->super_move(@buddies);
}

method allstar (@args) {
    no_more(allstar => @args);
    Acme::PrettyCure->allstar;
}

method image (@args) {
    my ($protocol, $width) = ('auto', 40);
    options(permute => \@args, 'protocol=s' => \$protocol, 'width=i' => \$width);
    my ($name, @more) = @args;
    usage_error('image takes the name of a girl (CureBlack, ...)') unless defined $name;
    no_more(image => @more);
    my @protocols = ('auto', @Acme::PrettyCure::Image::Terminal::PROTOCOLS);
    usage_error("--protocol takes @protocols: $protocol")
        unless grep { $_ eq $protocol } @protocols;
    usage_error("--width takes a number of cells, 1 or more: $width") unless $width > 0;
    Acme::PrettyCure->girl($name)->image(
        protocol => $protocol,
        width    => $width,
        defined $http      ? (http      => $http)      : (),
        defined $cache_dir ? (cache_dir => $cache_dir) : (),
    );
}

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::CLI - precure コマンド

=head1 SYNOPSIS

  exit Acme::PrettyCure::CLI->new->run(@ARGV);

=head1 DESCRIPTION

C<precure> コマンド（C<script/precure>）の中身。サブコマンドごとにメソッドがあり、C<run> が引数を読んで、終了コード（成功は 0、実行中の失敗は 1、引数の誤りは 2）を返す。使い方は L<Acme::PrettyCure> の「precure コマンド」。

=cut
