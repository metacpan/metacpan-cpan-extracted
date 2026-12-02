package Liveman::CoverBadge;

use common::sense;
use File::Basename qw/dirname/;
use File::Slurper qw/read_text write_text/;
use File::Path qw/mkpath/;

# Конструктор
sub new {
	my $cls = shift;
	
	bless {
        coverage_html => 'cover_db/coverage.html',
        badge_path => 'doc/badges/total.svg',
		template => << 'END',
<?xml version="1.0"?>
<svg xmlns="http://www.w3.org/2000/svg" width="112" height="20"><linearGradient id="smooth" x2="0" y2="100%"><stop stop-opacity=".1" offset="0" stop-color="#bbb"/><stop offset="1" stop-opacity=".1"/></linearGradient><clipPath id="round"><rect width="112" rx="3" height="20" fill="#fff"/></clipPath><g clip-path="url(#round)"><rect width="65" fill="$FILL" height="20"/><rect width="47" x="65" fill="$COLOR" height="20"/><rect width="112" fill="url(#smooth)" height="20"/></g><g font-family="DejaVu Sans,Verdana,Geneva,sans-serif" font-size="11" fill="#fff" text-anchor="middle"><text y="15" fill="#010101" x="33.5" fill-opacity=".3">$LEFT</text><text y="14" x="33.5">$LEFT</text><text x="87.5" fill-opacity=".3" fill="#010101" y="15">$RIGHT</text><text y="14" x="87.5">$RIGHT</text></g></svg>
END
        @_
	}, ref $cls || $cls;
}

# Создаёт svg
sub svg {
	my ($self, $percentage) = @_;

    my $color = $percentage >= 90 ? '#00FA9A' :
                $percentage >= 80 ? '#ADFF2F' :
                $percentage >= 70 ? '#FFFF00' : '#DC143C';

	my $svg = $self->{template};
	$svg =~ s/\$LEFT/coverage/g;
	$svg =~ s/\$RIGHT/$percentage%/g;
	$svg =~ s/\$COLOR/$color/g;
	$svg =~ s/\$FILL/#24292E/g;
	$svg
}

# Загружает покрытие из отчёта html
sub load {
	my ($self) = @_;
	
    my $report = read_text $self->{coverage_html};

    ($self->{coverage}) =  $report =~ m!(\d+(?:\.\d+)?)\s*</td>\s*</tr>\s*</tfoot>!s;

    $self
}

# Сохраняет бэйдж
sub save {
	my ($self) = @_;

	mkpath dirname $self->{badge_path};
	
    write_text $self->{badge_path}, $self->svg($self->{coverage});

    $self
}

1;

__END__

=encoding utf-8

=head1 NAME

Liveman::CoverBadge - creates an SVG cover badge from an html report and saves it to a file

=head1 SYNOPSIS

	use Liveman::CoverBadge;
	
	my $cover_badge = Liveman::CoverBadge->new;
	
	$cover_badge->{coverage_html}  # => cover_db/coverage.html
	$cover_badge->{badge_path}     # => doc/badges/total.svg

=head1 DESCRIPTION

The module reads the coverage percentage from the html report C<Devel::Cover> (C<cover_db/coverage.html>), draws an SVG badge C<coverage XX%> with the threshold color and saves it in C<doc/badges/total.svg>.

Color depends on coating:

=over

=item * C<< E<gt>= 90 >> - C<#00FA9A> (green);

=item * C<< E<gt>= 80 >> - C<#ADFF2F> (yellow-green);

=item * C<< E<gt>= 70 >> – C<#FFFF00> (yellow);

=item * otherwise - C<#DC143C> (red).

=back

The module is used automatically in C<Liveman::tests> after running tests with coverage.

=head1 SUBROUTINES

=head2 new (%param)

Constructor. Sets default paths and SVG template:

=over

=item * C<coverage_html> – path to the html report (default C<cover_db/coverage.html>);

=item * C<badge_path> – path to the badge file (default C<doc/badges/total.svg>);

=item * C<template> – SVG template with placeholders C<$LEFT>, C<$RIGHT>, C<$COLOR>, C<$FILL>.

=back

	my $cover_badge = Liveman::CoverBadge->new;
	
	$cover_badge->{coverage_html}  # => cover_db/coverage.html
	$cover_badge->{badge_path}     # => doc/badges/total.svg

You can override the paths:

	my $cover_badge = Liveman::CoverBadge->new(badge_path => 'doc/cover.svg');
	
	$cover_badge->{badge_path}  # => doc/cover.svg

=head2 svg ($percentage)

Returns an SVG badge string for the given coverage percentage. The color is selected based on the threshold.

	my $cover_badge = Liveman::CoverBadge->new;
	
	my $svg = $cover_badge->svg(95);
	$svg =~ /coverage/  # -> 1
	$svg =~ /95%/       # -> 1
	$svg =~ /#00FA9A/   # -> 1

Color thresholds:

	my $cover_badge = Liveman::CoverBadge->new;
	
	$cover_badge->svg(90) =~ /#00FA9A/  # -> 1
	$cover_badge->svg(89) =~ /#ADFF2F/  # -> 1
	$cover_badge->svg(80) =~ /#ADFF2F/  # -> 1
	$cover_badge->svg(79) =~ /#FFFF00/  # -> 1
	$cover_badge->svg(70) =~ /#FFFF00/  # -> 1
	$cover_badge->svg(69) =~ /#DC143C/  # -> 1

=head2 load ()

Reads the html coverage report and stores the percentage in C<coverage>.

File cover_db/coverage.html:

	<table><tfoot><tr><td>Total coverage</td><td class="pc">75.5</td></tr></tfoot></table>



	my $cover_badge = Liveman::CoverBadge->new->load;
	
	$cover_badge->{coverage}  # -> 75.5

If the report does not contain coverage data, C<coverage> remains undefined.

=head2 save ()

Saves the badge in C<badge_path>, creating directories if necessary. The SVG is built using the already loaded C<coverage>.

	my $cover_badge = Liveman::CoverBadge->new->load->save;
	
	-e 'doc/badges/total.svg'  # -> 1
	
	my $badge = do { open my $f, '<', 'doc/badges/total.svg' or die $!; local $/; <$f> };
	$badge =~ /coverage/  # -> 1
	$badge =~ /75.5%/     # -> 1

=head1 AUTHOR

Yaroslav O. Kosmina L<mailto:dart@cpan.org>

=head1 LICENSE

⚖ B<GPLv3>

=head1 COPYRIGHT

The Liveman::CoverBadge module is copyright © 2026 Yaroslav O. Kosmina. Rusland. All rights reserved.
