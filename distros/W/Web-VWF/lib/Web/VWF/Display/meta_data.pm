package Web::VWF::Display::meta_data;

# Display the meta-data page - the internal status of the server and VWF system

# TODO:  Add breakdown by browser name; the chart counts the types of client
# (web, mobile, search engine, ...), which is not the same thing

use strict;
use warnings;

use version; our $VERSION = version->declare('0.005.0');

use parent 'Web::VWF::Display';

# 0.23 and earlier take positional arguments (render_pie_chart_snippet($data,
# $opts)) and die "Data must be an array of arrays" on the hashes passed here;
# 0.24 was the first to take them, and the charts were built and tested on 0.30.
use HTML::D3 0.30;

# Filesys::Df refuses to install on Windows, so Makefile.PL does not require it
# there.  A server without it just has no disk figure: df() then answers as if
# the call had failed, which get_server_metrics() already copes with.
BEGIN {
	if(!eval { require Filesys::Df; Filesys::Df->import(); 1 }) {
		no strict 'refs';	## no critic (ProhibitNoStrict)
		*{__PACKAGE__ . '::df'} = sub { return };
	}
}

use List::Util qw(max sum0);
use Scalar::Util qw(looks_like_number);
use POSIX qw(strftime);
use Readonly;
use System::Info;
use Sys::MemInfo;
use Time::Piece;
use Time::Seconds;

# The browser types counted in the breakdown chart.
# Keep this in step with Web::VWF::Display::_types() and CGI::Info::browser_type().
Readonly my @BROWSER_TYPES => ('web', 'mobile', 'search', 'robot', 'ai');

# A request cannot have taken longer than the window these charts cover, so a
# duration beyond one day is not a measurement but a stale row written by the
# old timer bug (about 1.8e12 ms).  One such row would otherwise dominate the
# average, the 95th percentile and the slow-endpoint list for a whole day.
Readonly my $MAX_DURATION_MS => ONE_DAY * 1000;

# How the framework writes the time of a request in the log
Readonly my $LOG_TIME_FORMAT => '%Y-%m-%d %H:%M:%S';
# A template needs this many requests before its latency means anything, and only
# the slowest few are charted
Readonly my $MIN_SAMPLES => 5;
Readonly my $SLOWEST_SHOWN => 10;

# What each panel says when it has nothing to draw.  An empty frame looks like
# a broken chart, so every chart area explains itself instead - and the page
# has one place, not two, where that wording lives.
Readonly my $NO_REQUESTS => '<p>No requests logged yet.</p>';
Readonly my $NO_RECENT_REQUESTS => '<p>No requests logged in the last 24 hours.</p>';
Readonly my $NO_DURATIONS => '<p>No request durations logged in the last 24 hours.</p>';
Readonly my $NOT_ENOUGH_SAMPLES => '<p>Not enough data yet to rank endpoints.</p>';

sub html {
	my $self = shift;
	my %args = (ref($_[0]) eq 'HASH') ? %{$_[0]} : @_;

	my $vwf_log = $args{'vwf_log'} or die "Missing 'vwf_log' handle";
	my $domain_name = $self->{'info'}->domain_name();

	# --- Browser breakdown: one slice per browser type ---
	my @browser;
	foreach my $type (@BROWSER_TYPES) {
		my @entries = $vwf_log->type({ domain_name => $domain_name, type => $type });
		push @browser, [$type, scalar(@entries)];
		if($self->{'logger'}) {
			$self->{'logger'}->debug("$type = " . scalar(@entries));
		}
	}

	# --- Server metrics using CPAN modules ---
	my $server_metrics = $self->get_server_metrics();

	# --- Traffic metrics from vwf_log ---
	my $traffic_metrics = $self->get_traffic_metrics($vwf_log, $domain_name);

	# --- HTTP status breakdown: one slice per status code ---
	my %status_count;
	foreach my $http_code ($vwf_log->http_code({ domain_name => $domain_name })) {
		$status_count{$http_code}++;
	}
	my @status = map { [$_, $status_count{$_}] } sort keys %status_count;

	my $rate_24h = $self->get_request_rate_24h($vwf_log, $domain_name);
	my $latency_24h = $self->get_latency_24h($vwf_log, $domain_name);
	my $slow = $self->get_slow_endpoints_24h($vwf_log, $domain_name);

	# The charts are built here and the template only places them.  HTML::D3
	# escapes the labels it writes into the page, so nothing from the access log
	# is trusted as markup.  A chart with no data is a placeholder, never an
	# empty frame.
	# responsive gives each SVG a viewBox, so that it scales to its panel; without
	# it the chart is a fixed 800x400 and the panel cuts off the axis labels, the
	# values and the bottom of the pies.
	my $charts = HTML::D3->new(width => 800, height => 400, responsive => 1);
	my $browser_chart = (grep { $_->[1] } @browser)
		? _scoped_snippet($charts->render_pie_chart_snippet({ data => \@browser, id => 'browser_chart', donut => 1, sort_slices => 'value' }))
		: $NO_REQUESTS;
	my $status_chart = @status
		? _scoped_snippet($charts->render_pie_chart_snippet({ data => \@status, id => 'status_chart', donut => 1, sort_slices => 'label' }))
		: $NO_REQUESTS;
	# B::Lint reads an array dereference in a conditional as an implicit scalar
	# context and fails CI over it; scalar() is the count that was wanted anyway.
	my $rate_chart = scalar(@{$rate_24h->{'total'}})
		? _scoped_snippet($charts->render_multi_series_line_chart_snippet({
			series_data => _series(['Requests', $rate_24h->{'total'}], ['Errors', $rate_24h->{'errors'}]),
			id => 'rate_chart', x_label => 'Hour', y_label => 'Requests',
		}))
		: $NO_RECENT_REQUESTS;
	my $latency_chart = scalar(@{$latency_24h->{'avg'}})
		? _scoped_snippet($charts->render_multi_series_line_chart_snippet({
			series_data => _series(['Average', $latency_24h->{'avg'}], ['P95', $latency_24h->{'p95'}]),
			id => 'latency_chart', x_label => 'Hour', y_label => 'Milliseconds',
		}))
		: $NO_DURATIONS;
	my $slow_chart = scalar(@{$slow})
		? _scoped_snippet($charts->render_bar_chart_snippet({
			data => $slow, id => 'slow_chart', orientation => 'horizontal',
			sort_bars => 'value', show_values => 1, value_label => 'ms',
		}))
		# Too few requests to rank anything is normal, not an error
		: $NOT_ENOUGH_SAMPLES;

	return $self->SUPER::html({
		server => $server_metrics,
		traffic => $traffic_metrics,
		browser_chart => $browser_chart,
		status_chart => $status_chart,
		rate_chart => $rate_chart,
		latency_chart => $latency_chart,
		slow_chart => $slow_chart,
	});
}

# HTML::D3's multi-series charts take {name, data => [{label, value}, ...]};
# the counting methods above return [label, value] pairs.
sub _series
{
	my @series = @_;

	return [ map {
		my ($name, $points) = @{$_};
		{
			name => $name,
			data => [ map { { label => $_->[0], value => $_->[1] } } @{$points} ],
		}
	} @series ];
}

# The pie snippet writes its script at the top level of the page, while the
# line and bar snippets wrap theirs in a function.  Two pies on one page would
# therefore both declare "const data": the second script dies with
# "Identifier 'data' has already been declared" and leaves an empty frame.
# Giving every snippet its own function makes them independent; the snippets
# that already wrap themselves are simply wrapped twice, which is harmless.
sub _scoped_snippet
{
	my ($result) = @_;

	my $html = $result->{'html'};
	$html =~ s{(<script\b[^>]*>)(.*?)(</script>)}{$1 . "(function () {\n" . $2 . "\n})();\n" . $3}gse;

	return $html;
}

sub get_server_metrics {
	my $metrics = {};

	# CPU info
	my $si = System::Info->new;
	$metrics->{cpu_count} = $si->ncpu // 0;
	$metrics->{cpu_type} = $si->cpu_type // '';

	# Disk usage
	if(my $df = df('/')) {
		# prefer 'per' if present
		# A filesystem reporting no blocks has no meaningful percentage
		$metrics->{disk_used_pct} = $df->{per}
			// ($df->{blocks} ? int(100 * ($df->{blocks} - $df->{bfree}) / $df->{blocks}) : undef);
	} else {
		$metrics->{disk_used_pct} = undef;
	}

	# Memory usage (via Sys::MemInfo)
	my $total_mem = Sys::MemInfo::totalmem();
	my $free_mem = Sys::MemInfo::freemem();
	if (defined $total_mem && defined $free_mem && $total_mem > 0) {
		$metrics->{memory_used_pct} = int(100 * ($total_mem - $free_mem) / $total_mem);
	} else {
		$metrics->{memory_used_pct} = 0;
	}

	return $metrics;
}

# ------------------------------
# Traffic metrics from vwf_log
# ------------------------------

sub get_traffic_metrics {
	my (undef, $vwf_log, $domain_name) = @_;

	my @recent = map { $_->[1] } @{_rows_since($vwf_log, $domain_name, ONE_HOUR)};

	# Active users are counted by address
	my %ips = map { ($_->{ip} // 'unknown') => 1 } @recent;
	my $errors = grep { ($_->{http_code} // 0) >= 400 } @recent;

	return {
		requests_per_hour => scalar(@recent),
		active_users => scalar(keys %ips),
		errors_last_hour => $errors,
	};
}

sub get_request_rate_24h {
	my (undef, $vwf_log, $domain_name) = @_;

	my %buckets;

	foreach my $found (@{_rows_since($vwf_log, $domain_name, ONE_DAY)}) {
		my ($tp, $entry) = @{$found};

		my $bucket = _hour_key($tp);
		$buckets{$bucket}{label} = _hour_label($tp);

		$buckets{$bucket}{total}++;
		if(($entry->{http_code} // 0) >= 400) {
			$buckets{$bucket}{errors}++;
		}
	}

	# One [label, value] pair per hour, ready for HTML::D3
	my (@total, @errors, @error_pct);

	foreach my $key (sort keys %buckets) {
		my $hour = $buckets{$key}{label};
		my $total = $buckets{$key}{total} // 0;
		my $errors = $buckets{$key}{errors} // 0;

		push @total, [$hour, $total];
		push @errors, [$hour, $errors];
		push @error_pct, [$hour, $total ? 0 + sprintf('%.2f', ($errors / $total) * 100) : 0];
	}

	return {
		total => \@total,
		errors => \@errors,
		error_pct => \@error_pct,
	};
}

sub get_latency_24h {
	my (undef, $vwf_log, $domain_name) = @_;

	my (%buckets, %labels);

	foreach my $found (@{_rows_since($vwf_log, $domain_name, ONE_DAY)}) {
		my ($tp, $entry) = @{$found};
		next unless(_is_duration($entry->{duration_ms}));

		my $bucket = _hour_key($tp);
		$labels{$bucket} = _hour_label($tp);

		push @{ $buckets{$bucket} }, $entry->{duration_ms};
	}

	my (@avg, @p95);

	foreach my $key (sort keys %buckets) {
		my $hour = $labels{$key};
		my @vals = @{ $buckets{$key} };

		# Never eval() log contents: a crafted duration_ms would run as Perl
		push @avg, [$hour, int(sum0(@vals) / scalar(@vals))];
		push @p95, [$hour, _percentile_95(\@vals)];
	}

	return {
		avg => \@avg,
		p95 => \@p95,
	};
}

sub get_slow_endpoints_24h {
	my (undef, $vwf_log, $domain_name) = @_;

	# Collect the durations of each template
	my %durations;

	foreach my $found (@{_rows_since($vwf_log, $domain_name, ONE_DAY)}) {
		my $row = $found->[1];
		next unless(_is_duration($row->{duration_ms}) && ($row->{duration_ms} > 0));

		push @{ $durations{$row->{template} // ''} }, $row->{duration_ms};
	}

	# Rank by the 95th percentile, leaving out those with too few to judge
	my @ranked = sort { $b->[1] <=> $a->[1] }
		map { [$_, _percentile_95($durations{$_})] }
		grep { scalar(@{ $durations{$_} }) >= $MIN_SAMPLES }
		keys %durations;
	splice(@ranked, $SLOWEST_SHOWN) if(scalar(@ranked) > $SLOWEST_SHOWN);

	# [label, value] pairs.  The labels stay as the log wrote them; HTML::D3
	# escapes them when it writes the chart.
	my @dp;
	foreach my $row (@ranked) {
		my ($label, $p95) = @{$row};
		$label =~ s/^.+\/templates\///;
		# The chart has little room for a label and cuts off the start of a long
		# one, which is the part that tells them apart.  Keep the page, and the
		# language and client type, so that two templates never share a label.
		$label =~ s{\A(.+?)/Web/VWF/Display/(.+)\.tmpl\z}{$2 ($1)};

		push @dp, [$label, $p95];
	}

	return \@dp;
}

# Purpose: the requests of one site in the last so many seconds.
# Entry: the log handle, the domain name and the length of the period.
# Exit: a reference to a list of [ Time::Piece, row ]; rows without a readable
# time are left out.
# Side effects: reads the log.
sub _rows_since
{
	my ($vwf_log, $domain_name, $seconds) = @_;

	# strptime() reads the local times in the log as UTC, so shift to match
	my $start = time() - $seconds + _utc_offset();

	my @rows;
	foreach my $row ($vwf_log->selectall_array({ domain_name => $domain_name })) {
		next unless((ref($row) eq 'HASH') && $row->{time});

		my $tp = eval { Time::Piece->strptime($row->{time}, $LOG_TIME_FORMAT) };
		next unless($tp && ($tp->epoch() >= $start));

		push @rows, [$tp, $row];
	}
	return \@rows;
}

# Purpose: is a value from the log a believable duration?  The log is data, not
# code: only numbers are durations.
# Entry: any value.
# Exit: true or false.
# Side effects: none.
sub _is_duration
{
	my $value = shift;

	return defined($value) && looks_like_number($value) && ($value <= $MAX_DURATION_MS);
}

# Purpose: the 95th percentile.
# Entry: a reference to a list of at least one number, in any order.
# Exit: the value 95% of the way through them.
# Side effects: none.
sub _percentile_95
{
	my @sorted = sort { $a <=> $b } @{ $_[0] };

	return $sorted[int(0.95 * $#sorted)];
}

# The 24 hours behind us cross midnight, so the hour of the day alone neither
# puts the points in order nor tells the end of yesterday's hour from the start
# of today's.  Buckets are keyed, and so sorted, by date and hour.
sub _hour_key
{
	my ($tp) = @_;

	return $tp->strftime('%Y-%m-%d %H');
}

# The day of the week is enough to tell two days apart, and is short enough for
# the axis of a chart
sub _hour_label
{
	my ($tp) = @_;

	return $tp->strftime('%a %H:00');
}

sub _utc_offset
{
	my $local_time = time();
	my @local = localtime($local_time);
	my @gmt = gmtime($local_time);

	# Convert both to seconds since midnight
	my $local_seconds = $local[2] * 3600 + $local[1] * 60 + $local[0];
	my $gmt_seconds = $gmt[2] * 3600 + $gmt[1] * 60 + $gmt[0];

	# Account for day boundary crossing
	my $day_diff = $local[3] - $gmt[3];
	if ($day_diff > 1) { $day_diff = -1; }	# wrapped backwards
	if ($day_diff < -1) { $day_diff = 1; }	# wrapped forwards

	return $local_seconds - $gmt_seconds + ($day_diff * 86400);
}

1;

=encoding utf8

=head1 NAME

Web::VWF::Display::meta_data - The status page: the server and its traffic

=head1 VERSION

Version 0.005.0

=head1 SYNOPSIS

	# Reached as ?page=meta_data, when the site lists it in <display>
	my $page = Web::VWF::Display::meta_data->new({ config => $config, info => $info, lingua => $lingua });
	print $page->as_string({ vwf_log => $vwf_log }) if($page);

=head1 DESCRIPTION

A dashboard for the site's owner.  It reads the access log through the
C<vwf_log> handle (see L<Web::VWF::Data::vwf_log>) and shows the server's CPUs,
memory and disk, the counts of requests, and five L<HTML::D3> charts: the
browser types, the HTTP status codes, requests and errors per hour, latency per
hour, and the slowest endpoints.  A chart with nothing to draw is replaced by a
sentence saying so.  It needs L<HTML::D3> 0.30 or later.

An access log with no requests in it, as on a new site or just after the log
is rotated, is not an error: the charts say that there is nothing to show.

=head1 METHODS

=head2 html

Needs the C<vwf_log> handle and dies without it.  Returns the HTML from
F<meta_data.tmpl>.

=head3 API SPECIFICATION

=head4 INPUT

	{ vwf_log => { type => 'object' } }

=head4 OUTPUT

	{ type => 'string' }

=head2 get_server_metrics

The state of the server as a hash reference: C<cpu_count>, C<cpu_type>,
C<disk_used_pct> (undef when L<Filesys::Df> is not installed) and
C<memory_used_pct>.

=head2 get_traffic_metrics

Takes the log handle and the domain name.  Returns a hash reference with
C<requests_per_hour>, C<active_users> (distinct addresses) and C<errors_last_hour>
for the last hour.

=head2 get_request_rate_24h

Takes the log handle and the domain name.  Returns C<{ total, errors, error_pct }>,
each a list of C<[ hour, value ]> pairs for the last 24 hours, oldest first.  An
hour is labelled with its day, such as C<Mon 13:00>.

=head2 get_latency_24h

Takes the log handle and the domain name.  Returns C<{ avg, p95 }>, each a list of
C<[ hour, milliseconds ]> pairs for the last 24 hours, ordered and labelled as
for L</get_request_rate_24h>.  Durations over a day are
log rows written by an old bug and are left out.

=head2 get_slow_endpoints_24h

Takes the log handle and the domain name.  Returns up to ten C<[ template,
milliseconds ]> pairs, the 95th percentile of the slowest templates in the last
24 hours, ignoring any that were asked for fewer than five times.

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2010-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut
