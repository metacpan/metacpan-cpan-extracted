package App::SeismicUnixGui::developer::code::sunix::sfdoc;

use strict;
use warnings;
use File::Spec;
our $VERSION = '0.0.2';

sub new { bless {}, shift }

sub read_document {

    my ($self, $program) = @_;

    die "Expected a Madagascar program name such as sfget\n"
        unless defined $program && $program =~ /\Asf[A-Za-z0-9_]+\z/;

    # Locate the Madagascar documentation directory.
    my $dir;

    if (defined $ENV{SF_DOC_DIR} && length $ENV{SF_DOC_DIR}) {

        $dir = $ENV{SF_DOC_DIR};

    }
    else {

        my $RSFROOT = $ENV{RSFROOT};

        die "Environment variable RSFROOT is not defined\n"
            unless defined $RSFROOT && length $RSFROOT;

        $dir = File::Spec->catdir(
            $RSFROOT,
            'share',
            'doc',
            'madagascar',
            'txt'
        );
    }

    die "Documentation directory does not exist: $dir\n"
        unless -d $dir;

    my $path = File::Spec->catfile($dir, "$program.txt");

    open my $fh, '<', $path or die "Cannot read $path: $!\n";

    my @lines = <$fh>;

    close $fh or die "Cannot close $path: $!\n";

    s/\r?\n\z// for @lines;

    return $self->window_axes(\@lines) if $program eq "sfwindow";
    return \@lines;
}

# sfwindow uses # for the axis, not a literal parameter name. The RSF
# header defines SF_MAX_DIM as 9. Omit optional settings unless selected:
# n and max, for example, describe alternative limits on a window.
sub window_axes {
    my ($self, $lines) = @_;
    my (@expanded, $parameters);
    for my $line (@$lines) {
        if ($line =~ /^\s*\[([A-Z][A-Z0-9 _-]*)\]\s*$/) {
            $parameters = $1 eq 'PARAMETERS';
        }
        if ($parameters && $line =~ /^\s*(\w+)\s*\|\s*(d|f|j|max|min|n)#\s*\|\s*=\s*([^|]*)\|([^|]*)\|(.*)$/) {
            my ($type, $base, $default, $range, $description) = ($1,$2,$3,$4,$5);
            $default =~ s/\s+$//;
            for my $axis (1 .. 9) {
                my $detail = $description;
                $detail =~ s/#-th dimension/dimension $axis/g;
                $detail .= " (Madagascar default: $default)" if length $default;
                push @expanded, "$type | $base$axis | = |$range| $detail";
            }
        } else {
            push @expanded, $line;
        }
    }
    return \@expanded;
}

# Keep the two arrays aligned, including parameters with no default.
sub parameters {

    my ($self, $lines) = @_;
    my (@names, @values);
    my $inside = 0;

    for my $line (@$lines) {
        if ($line =~ /^\s*(?:\[PARAMETERS\]|PARAMETERS)\s*$/) {
            $inside = 1;
            next;
        }
        next unless $inside;
        last if $line =~ /^\s*(?:\[[A-Z][A-Z0-9 _-]*\]|[A-Z][A-Z ]*)\s*$/;

        my ($name, $value);

        if ($line =~ /^\s*[^|]+\|\s*([^|\s]+)\s*\|\s*=\s*([^|]*)/) {
            ($name, $value) = ($1, $2);
            $value =~ s/\s+\z//;
        } elsif ($line =~ /^\s*\S+\s+([\w#]+)\s*=([^\s\[]*)/) {
            ($name, $value) = ($1, $2);
        } else {
            next;
        }

        push @names, $name;
        push @values, $value;
    }

    return { _names => \@names, _values => \@values };
}

=head1 sfdoc

=head2 CHANGES and their DATES

V0.0.2 December 18, 2026. Expand sfwindow axis placeholders into
numbered names for configuration, Perl methods and POD. Keep optional
axis values empty so Madagascar determines the defaults at runtime.

V0.0.1 December 18, 2026. Format Madagascar sections and parameter
names as POD headings for the Tk viewer without changing the raw input.

=cut

sub pod_header {
    my ($self, $program, $lines) = @_;
    my @pod = ('=encoding utf8', '=head1 NAME');
    my $section = '';
    my @text = @$lines;
    my $title = $program;
    if (@text && $text[0] =~ /^Program\s+\Q$program\E\s*\|\s*(.*)/) {
        $title .= " - $1";
        shift @text;
    }
    push @pod, _pod_text($title);
    for my $line (@text) {
        next if $line =~ /^\s*$/;
        if ($line =~ /^\s*\[([A-Z][A-Z0-9 _-]*)\]\s*$/ ||
            $line =~ /^(SYNOPSIS|COMMENTS|PARAMETERS|DIRECTORY)\s*$/) {
            $section = $1;
            push @pod, "=head1 $section";
            next;
        }
        if ($section eq 'PARAMETERS') {
            if ($line =~ /^\s*([^|]+?)\s*\|\s*(\w+)\s*\|\s*=\s*([^|]*)\|([^|]*)\|(.*)$/) {
                my ($type, $name, $value, $range, $description) = ($1,$2,$3,$4,$5);
                s/^\s+|\s+$//g for $type, $value, $range, $description;
                push @pod, "=head2 $name", "B<Type:> " . _pod_text($type)
                    . (length $value ? "    B<Default:> " . _pod_text($value) : '')
                    . (length $range ? "    B<Values:> " . _pod_text($range) : '');
                push @pod, _pod_text($description) if length $description;
                next;
            }
            push @pod, "=head2 $1" if $line =~ /^\s*\S+\s+(\w+)\s*=/;
        }
        push @pod, $section eq 'SYNOPSIS' ? "    $line" : _pod_text($line);
    }
    push @pod, '=head1 MODULE NOTES', "=head2 User's notes (Juan Lorenzo)",
        'untested', '=cut', '=head2 CHANGES and their DATES', '=cut';
    return join("\n\n", @pod) . "\n\n";
}

# Keep literal angle brackets and leading equals signs out of POD syntax.
sub _pod_text {
    my ($text) = @_;
    return $text if $text =~ /^\s/;
    $text =~ s/</E<lt>/g;
    $text =~ s/^=/E<61>/;
    return $text;
}

1;
