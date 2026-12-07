package PXDE::DesktopEntry::Exec;
use v5.36;
use Carp qw(croak);

# Input is already decoded using desktop-entry string escaping. Do not use a
# shell lexer: its quotes, interpolation and concatenation rules are different.
sub compile ($class, $command) {
    croak 'Exec is empty' if !defined($command) || $command eq '';
    croak 'Exec must contain only ASCII text without NUL' if $command =~ /[^\x01-\x7f]/;
    my @tokens;
    pos($command) = 0;
    while (pos($command) < length($command)) {
        $command =~ /\G +/gc;
        last if pos($command) == length($command);
        my ($word, $quoted) = ('', 0);
        if ($command =~ /\G"/gc) {
            $quoted = 1;
            my $closed;
            while ($command =~ /\G(.)/gcs) {
                my $char = $1;
                if ($char eq '"') { $closed = 1; last }
                if ($char eq '\\') {
                    $command =~ /\G(["`\$\\])/gc or croak 'Invalid escape in quoted Exec argument';
                    $char = $1;
                }
                elsif ($char eq '$' || $char eq '`') {
                    croak 'Unescaped dollar sign or backtick in quoted Exec argument';
                }
                $word .= $char;
            }
            croak 'Unclosed quote in Exec' unless $closed;
            croak 'Exec arguments must be quoted in whole'
                if pos($command) < length($command) && substr($command, pos($command), 1) ne ' ';
        }
        else {
            $command =~ /\G([^ ]+)/gc or croak 'Invalid Exec argument';
            $word = $1;
            croak 'Reserved character in unquoted Exec argument'
                if $word =~ /[\x00-\x20\x7f"'\\><~|&;\$*?#()`]/;
        }
        # Compile pieces now, so replacements containing percent signs cannot
        # accidentally be expanded again.
        my @parts;
        while (length $word) {
            if ($word =~ s/\A([^%]+)//) { push @parts, $1; next }
            $word =~ s/\A%(.)//s or croak 'Trailing percent sign in Exec';
            my $code = $1;
            croak "Unknown Exec field code %$code" unless $code =~ /\A[%fFuUickdDnNvm]\z/;
            croak 'Field codes inside quoted Exec arguments are undefined'
                if $quoted && $code ne '%';
            push @parts, $code eq '%' ? '%' : \$code;
        }
        push @tokens, \@parts;
    }
    croak 'Exec has no executable' unless @tokens;
    my $file_codes = 0;
    for my $index (0 .. $#tokens) {
        my $parts = $tokens[$index];
        for my $part (@$parts) {
            next unless ref $part;
            croak 'Field codes are not supported in the executable' if $index == 0;
            $file_codes++ if $$part =~ /[fFuU]/;
            croak "%$$part must be a separate argument" if $$part =~ /[FUi]/ && @$parts != 1;
        }
    }
    croak 'Exec has more than one file or URL field code' if $file_codes > 1;
    my $exe = join '', @{ $tokens[0] };
    croak 'Exec executable is empty or contains equals' if $exe eq '' || $exe =~ /=/;
    croak 'Exec executable must be absolute or a bare name' if $exe =~ m{/} && $exe !~ m{\A/};
    return bless { tokens => \@tokens }, $class;
}

sub expand ($self, %option) {
    my $files = delete($option{files}) // [];
    my $urls = delete($option{urls}) // [];
    my $name = delete($option{name}) // '';
    my $icon = delete($option{icon}) // '';
    my $file = delete($option{file}) // '';
    croak 'Unknown argv options: ' . join(', ', sort keys %option) if %option;
    for my $values ($files, $urls) {
        croak 'files and urls must be array references' unless ref($values) eq 'ARRAY';
        for (@$values) {
            croak 'Arguments must be defined scalars without NUL' if !defined || ref || /\0/;
        }
    }
    croak 'Supply files or urls, not both' if @$files && @$urls;
    my @out;
    for my $parts (@{ $self->{tokens} }) {
        my ($value, $keep) = ('', !@$parts); # preserve explicit ""
        for my $part (@$parts) {
            if (!ref $part) { $value .= $part; $keep = 1; next }
            my $code = $$part;
            if ($code =~ /[dDnNvm]/) { next }
            if ($code =~ /[fF]/ && @$urls) {
                croak 'File field codes require local files; download or convert URLs first';
            }
            my $input = @$urls ? $urls : $files;
            if ($code =~ /[fu]/) {
                croak "Single-item %$code cannot accept multiple inputs; launch once per item" if @$input > 1;
                if (@$input) { $value .= $input->[0]; $keep = 1 }
            }
            elsif ($code =~ /[FU]/) { push @out, @$input }
            elsif ($code eq 'i') { push @out, '--icon', $icon if length $icon }
            else {
                $value .= $code eq 'c' ? $name : $file;
                $keep = 1;
            }
        }
        push @out, $value if $keep;
    }
    croak 'Expanded argument contains NUL' if grep { /\0/ } @out;
    return @out;
}
1;

__END__

=head1 NAME

PXDE::DesktopEntry::Exec - Build command arguments

=head1 DESCRIPTION

This is an internal helper for L<PXDE::DesktopEntry>. Use its C<argv>
method instead of calling this class yourself. See
L<PXDE::DesktopEntry/BUILD COMMAND ARGUMENTS> for examples and options.

The methods in this helper may change. They are not part of the public API.

=head1 LICENSE

MIT. Copyright 2026 Joshua S. Day.

=cut
