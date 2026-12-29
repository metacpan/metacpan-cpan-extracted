package HTML::D3;

use 5.010;
use strict;
use warnings;

use Carp qw(carp);
use JSON::MaybeXS;

my $_JSON = JSON::MaybeXS->new(utf8 => 0);
use Object::Configure;
use Params::Get;
use Params::Validate::Strict;
use Scalar::Util qw(blessed looks_like_number);

=head1 NAME

HTML::D3 - A simple Perl module for generating charts using D3.js.

=head1 VERSION

Version 0.36

=cut

our $VERSION = '0.36';

# A Content-Security-Policy nonce: base64 or base64url, so it cannot end the
# attribute it is written into.
my $NONCE_RE = qr{\A[A-Za-z0-9+/_=-]+\z};

=head1 SYNOPSIS

    use HTML::D3;

    my $chart = HTML::D3->new(
        width => 1024,
        height => 768,
        title => 'Sample Bar Chart'
    );

    my $data = [
        ['Category 1', 10],
        ['Category 2', 20],
        ['Category 3', 30]
    ];

    my $html = $chart->render_bar_chart($data);
    print $html;

    $chart = HTML::D3->new(title => 'Sales Data');

    $data = [
        ['Product A', 100],
        ['Product B', 150],
        ['Product C', 200]
    ];

    $html = $chart->render_line_chart($data);
    print $html;

=head1 DESCRIPTION

HTML::D3 is a Perl module that provides functionality to create simple charts using D3.js.
The module generates HTML and JavaScript code to render the chart in a web browser.

Text in a chart's data and options is written into a C<E<lt>scriptE<gt>> so that it
cannot end the script: C<E<lt>> is written as C<\u003c>, which JavaScript reads back
as the same character.  An C<id> is written into an attribute, a selector and a
script, so it must be letters, digits, C<_> and C<->, not starting with a digit or
C<->.  Any other C<id> is ignored and the method's default used, so read the id a
method actually used from the C<svg_id> or C<table_id> it returns.

=head1 METHODS

The C<=head3 API SPECIFICATION> subsections use L<Params::Validate::Strict>
schema syntax (C<< type => 'arrayref' >> etc.) as a documentation convention.
The module is also used at runtime in C<new()> to validate constructor
arguments; it is therefore a required runtime dependency.  The schemas describe
the parameter contract in machine-readable notation and can be plumbed into a
WAF or test generator if desired.

=head2 new

    my $chart = HTML::D3->new(%args);

Creates a new HTML::D3 object.
Accepts the following optional arguments:

=over 4

=item * C<width> - The width of the chart (default: 800).

=item * C<height> - The height of the chart (default: 600).

=item * C<title> - The title of the chart (default: 'Chart').
It is plain text, escaped when it is written to the page: C<E<lt>> and C<&> appear
as themselves, and HTML in a title is shown rather than obeyed.

=item * C<nonce> - A Content-Security-Policy nonce.  Every C<E<lt>scriptE<gt>>
element the object writes, inline or not, then carries C<nonce="...">, so a page
whose policy is C<script-src 'nonce-...'> runs the chart without
C<'unsafe-inline'>.  It must be made of the characters a base64 or base64url
nonce uses (C<A-Z a-z 0-9 + / _ - =>), so it cannot end the attribute.  Give a
fresh one for each response, and never add it to markup afterwards: a nonce put
on every C<E<lt>scriptE<gt>> of a finished page would bless one injected through
the data as well.  Without it the elements are written as before.

=item * C<responsive> - If true, SVG elements are rendered with
C<viewBox> and C<width="100%"> instead of fixed pixel dimensions, so the
chart scales fluidly with its container; with no C<height> attribute, the
height follows the C<viewBox>'s proportions.  (C<height="auto"> is not a
valid value for the attribute: Chromium logs an error for it and ignores it.)
For snippet methods the per-call C<< opts => { responsive => 1 } >>
takes precedence over this object-level setting (default: 0).

=back

=cut

sub new
{
	my $class = shift;

	my $params = Params::Validate::Strict::validate_strict({
		args => Params::Get::get_params(undef, \@_) || {},
		schema => {
			height => {
				type => 'integer',
				optional => 1,
				minimum => 1,
			}, width => {
				type => 'integer',
				optional => 1,
				minimum => 1,
			}, title => {
				type => 'string',
				optional => 1,
			}, responsive => {
				type => 'boolean',
				optional => 1,
			}, nonce => {
				type => 'string',
				optional => 1,
				matches => $NONCE_RE,
			}
		}
	});

	if(!defined($class)) {
		if((scalar keys %{$params}) > 0) {
			carp(__PACKAGE__, ' use ->new() not ::new() to instantiate');
			return;
		}
		# When called as HTML::D3::new(undef) with no args, default to the package.
		# Passing args via ::new() is unsupported and carps above.
		$class = __PACKAGE__;
	} elsif(blessed($class)) {
		return bless { %{$class}, %{$params} }, ref($class);
	}

	$params = Object::Configure::configure($class, $params);

	return bless {
		width      => $params->{width}  || 800,
		height     => $params->{height} || 600,
		title      => $params->{title}  || 'Chart',
		responsive => $params->{responsive} || 0,
		(defined($params->{nonce}) ? (nonce => $params->{nonce}) : ()),
	}, $class;
}

# ─────────────────────────────────────────────────────────────────────────────
# The categorical colour schemes, written down once.
#
# The scheme names and the colours themselves live here and nowhere else.  The
# snippets inline these colours as a JavaScript array - not as a d3.scheme*
# expression - so a page draws the exact numbers palette() hands a map, and a
# change to d3's own palette cannot move a chart's colours under it.  Perl
# callers - a map, a legend, a static renderer - read the same colours through
# categorical_schemes(), palette() and colour_at().  A chart and a map of the
# same data therefore cannot disagree about what scheme 'set2' means, which two
# separate lists of names and colours eventually would.
#
# The colours are D3's own, in D3's order: the scheme arrays in
# d3-scale-chromatic 3.x, which is the version d3 v7 - what _head() loads -
# bundles.  Each entry names the d3 scheme it transcribes, so the palette can be
# checked against the library (t/d3-schemes.t does that when Node and d3 are
# installed), but the chart does not depend on d3 for the numbers it draws.
my %CATEGORICAL_SCHEMES = (
	tableau10 => {
		colours => [ '#4e79a7', '#f28e2c', '#e15759', '#76b7b2', '#59a14f',
			'#edc949', '#af7aa1', '#ff9da7', '#9c755f', '#bab0ab' ],
	}, category10 => {
		colours => [ '#1f77b4', '#ff7f0e', '#2ca02c', '#d62728', '#9467bd',
			'#8c564b', '#e377c2', '#7f7f7f', '#bcbd22', '#17becf' ],
	}, set2 => {
		colours => [ '#66c2a5', '#fc8d62', '#8da0cb', '#e78ac3',
			'#a6d854', '#ffd92f', '#e5c494', '#b3b3b3' ],
	}, set3 => {
		colours => [ '#8dd3c7', '#ffffb3', '#bebada', '#fb8072', '#80b1d3',
			'#fdb462', '#b3de69', '#fccde5', '#d9d9d9', '#bc80bd',
			'#ccebc5', '#ffed6f' ],
	}, paired => {
		colours => [ '#a6cee3', '#1f78b4', '#b2df8a', '#33a02c', '#fb9a99',
			'#e31a1c', '#fdbf6f', '#ff7f00', '#cab2d6', '#6a3d9a',
			'#ffff99', '#b15928' ],
	},
);

# The scheme a chart draws with when it is not told which one to use.
my $DEFAULT_CATEGORICAL_SCHEME = 'tableau10';

# The palette the charts that offer no scheme option draw with: the pie family
# and the multi-series line charts that predate the option have always drawn
# category10.  The colours are read from the definition above rather than
# written out again here, so that a chart with no choice and a chart told which
# scheme to use are the same palette and not two copies of it.
my $CATEGORY10_JS = _scheme_colours_js('category10');

# The sequential schemes a chart shades a number with -- the heatmap's cells and
# a treemap coloured by a measure -- and the d3 interpolator each one names.
# Only these names reach a script.
my %SEQUENTIAL_SCHEMES = (
	YlOrRd  => 'd3.interpolateYlOrRd',
	Blues   => 'd3.interpolateBlues',
	Greens  => 'd3.interpolateGreens',
	Purples => 'd3.interpolatePurples',
	RdPu    => 'd3.interpolateRdPu',
	YlGnBu  => 'd3.interpolateYlGnBu',
);

# The function a chart's script escapes text with before handing it to
# .html(): a tooltip or legend entry is markup, for its bold and its line
# breaks, and the text in it is the caller's -- labels, series names and data
# from a file -- so "<img onerror=...>" in a cell would otherwise run when the
# entry is drawn or hovered.  .text() needs none of this.  Written once here
# for the scripts that had no esc() of their own.
my $ESC_JS = q{function esc(s) { return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;'); }};

=head2 categorical_schemes

    my $names = HTML::D3->categorical_schemes();

Returns an arrayref of the names of the categorical colour schemes this module
can draw with, sorted alphabetically: C<category10>, C<paired>, C<set2>,
C<set3> and C<tableau10>.
These are the names the C<scheme> and C<color_scheme> options accept.

=cut

sub categorical_schemes
{
	return [ sort keys %CATEGORICAL_SCHEMES ];
}

=head2 palette

    my $colours = HTML::D3->palette('set2');

Returns an arrayref of the colours of one scheme - the same colours, in the same
order, that a chart drawn with C<< scheme => 'set2' >> draws with.
A map, a legend or a static renderer can therefore colour the same data the way
the chart does, from Perl, without a browser:

    my $scheme  = 'set2';
    my $colours = HTML::D3->palette($scheme);
    my $index   = 0;
    for my $category (@categories) {
        printf "%s is %s\n", $category, HTML::D3->colour_at($scheme, $index++);
    }

Dies with C<Unknown scheme: E<lt>nameE<gt>> for a name that is not in
C<categorical_schemes()>, rather than quietly returning the default scheme's
colours, so that a misspelt scheme is found where it is asked for.
The arrayref returned is a copy: pushing onto it does not change the palette.

=head3 API SPECIFICATION

=head4 Input

    {
        scheme => {
            type     => 'string',
            memberof => [ 'category10', 'paired', 'set2', 'set3', 'tableau10' ],
        },
    }

=head4 Output

    { type => 'arrayref' }

=cut

sub palette
{
	my $self = shift;
	my $params = Params::Validate::Strict::validate_strict({
		args   => Params::Get::get_params('scheme', \@_) // {},
		schema => { scheme => { type => 'string' } },
	});
	return [ @{_categorical_scheme($params->{scheme})->{colours}} ];
}

=head2 colour_at

    my $fill = HTML::D3->colour_at('tableau10', $index);

Returns the colour one scheme gives the C<$index>th category, counting from
zero, cyclically: an index past the end of the palette wraps around to its
start, which is how C<d3.scaleOrdinal> - what the snippets draw with - assigns
colours.
Colour 0 is the first colour of the scheme, the one C<render_histogram_snippet>
uses as the bar fill when it is given a C<scheme>.

The British spelling matches the C<colour_by_series> option.
Dies with C<Unknown scheme: E<lt>nameE<gt>> for an unknown scheme, and with
C<Colour index must be a non-negative integer> for an index that is not one.

=head3 API SPECIFICATION

=head4 Input

    {
        scheme => {
            type     => 'string',
            memberof => [ 'category10', 'paired', 'set2', 'set3', 'tableau10' ],
        },
        index => { type => 'integer', min => 0 },
    }

=head4 Output

    { type => 'string' }

=cut

sub colour_at
{
	my $self = shift;
	my ($scheme, $index);
	if (@_ == 1 && ref($_[0]) eq 'HASH') {
		my $h = $_[0];
		$scheme = $h->{scheme};
		$index  = $h->{index};
	} else {
		($scheme, $index) = @_;
	}
	die 'Colour index must be a non-negative integer'
		unless defined($index) && $index =~ /\A[0-9]+\z/;
	my $colours = _categorical_scheme($scheme)->{colours};
	return $colours->[$index % scalar(@$colours)];
}

=head2 render_bar_chart

    my $html = $chart->render_bar_chart($data);

Generates HTML and JavaScript code to render a bar chart. Accepts the following arguments:

=over 4

=item * C<$data> - An array reference containing data points. Each data point should
be an array reference with two elements: the label (string) and the value (numeric).

=back

Returns a string containing the HTML and JavaScript code for the chart.

=head3 Errors

=over 4

=item * Throws C<Data is not optional> when C<$data> is C<undef>.

=item * Throws C<Data must be an array of arrays> when C<$data> is not an ARRAY reference.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => {
		type => 'arrayref',
		element_type => [ 'string', 'number' ]
	}
    }

    Each element of C<$data> is C<[ Str, Num ]>; passing C<undef> or a
    non-arrayref dies.

=head4 Output

    Str -- complete HTML5 document starting with C<< <!DOCTYPE html> >>;
           D3.js loaded from CDN; bar chart rendered with C<d3.scaleBand>.

=cut

# Method to render a bar chart with given data
sub render_bar_chart {
	my $self  = shift;
	my $first = @_ ? $_[0] : undef;
	my $raw   = Params::Get::get_params('data', \@_) // {};
	if (!defined($raw->{data})) {
		die(defined($first) ? 'Data must be an array of arrays' : 'Data is not optional');
	}
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};

	# Generate JSON representation of data
	my $json_data = _script_json([
		map { { label => $_->[0], value => $_->[1] } } @$data
	]);

	# Generate HTML and D3.js JavaScript for rendering the bar chart
	my $html = $self->_preamble();
	$html .= $self->_head();
	$html .= <<"HTML";
<body>
    <h1 style="text-align: center;">@{[ $self->_title_html() ]}</h1>
    <svg id="chart" ${\ $self->_svg_attrs() }></svg>
    <script@{[ $self->_nonce_attr ]}>
	const data = $json_data;

	const svg = d3.select("#chart");
	const margin = { top: 20, right: 30, bottom: 40, left: 40 };
	const width = $self->{width} - margin.left - margin.right;
	const height = $self->{height} - margin.top - margin.bottom;

	// Set up scales for x and y axes
	const x = d3.scaleBand()
	    .domain(data.map(d => d.label))
	    .range([0, width])
	    .padding(0.1);

	const y = d3.scaleLinear()
	    .domain([0, d3.max(data, d => d.value)])
	    .nice()
	    .range([height, 0]);

	const chart = svg.append("g")
	    .attr("transform", `translate(\${margin.left},\${margin.top})`);

	// Add bars to the chart
	chart.append("g")
	    .selectAll("rect")
	    .data(data)
	    .join("rect")
	    .attr("x", d => x(d.label))
	    .attr("y", d => y(d.value))
	    .attr("height", d => height - y(d.value))
	    .attr("width", x.bandwidth())
	    .attr("fill", "steelblue");

	// Add the y-axis
	chart.append("g")
	    .call(d3.axisLeft(y));

	// Add the x-axis with labels rotated for better readability
	chart.append("g")
	    .attr("transform", `translate(0,\${height})`)
	    .call(d3.axisBottom(x))
	    .selectAll("text")
	    .attr("transform", "rotate(-45)")
	    .style("text-anchor", "end");
    </script>
</body>
</html>
HTML

    return $html;
}

=head2 render_animated_bar_chart

    my $html = $chart->render_animated_bar_chart($data);

Generates HTML and JavaScript code to render a bar chart where each bar grows
upward from the baseline on page load.  Bars are staggered so they rise
one-after-another from left to right.
Accepts the following arguments:

=over 4

=item * C<$data> - An array reference of data points.  Each data point is an
array reference with two elements: the label (string) and the value (numeric).

=back

Returns a string containing the complete HTML5 document.

=head3 Errors

=over 4

=item * Throws C<Data is not optional> when C<$data> is C<undef>.

=item * Throws C<Data must be an array of arrays> when C<$data> is not an ARRAY reference.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
    }

    Each element of C<$data> is C<[ Str, Num ]>; passing C<undef> or a
    non-arrayref dies.

=head4 Output

    Str -- complete HTML5 document; each bar animates from height=0 upward
           using C<d3.transition()> with a staggered per-bar delay.

=cut

sub render_animated_bar_chart {
	my $self  = shift;
	my $first = @_ ? $_[0] : undef;
	my $raw   = Params::Get::get_params('data', \@_) // {};
	if (!defined($raw->{data})) {
		die(defined($first) ? 'Data must be an array of arrays' : 'Data is not optional');
	}
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};

	my $json_data = _script_json([
		map { { label => $_->[0], value => $_->[1] } } @$data
	]);

	my $html = $self->_preamble();
	$html .= $self->_head();
	$html .= <<"HTML";
<body>
    <h1 style="text-align: center;">@{[ $self->_title_html() ]}</h1>
    <svg id="chart" ${\ $self->_svg_attrs() }></svg>
    <script@{[ $self->_nonce_attr ]}>
	const data = $json_data;

	const svg = d3.select("#chart");
	const margin = { top: 20, right: 30, bottom: 40, left: 40 };
	const width = $self->{width} - margin.left - margin.right;
	const height = $self->{height} - margin.top - margin.bottom;

	const x = d3.scaleBand()
	    .domain(data.map(d => d.label))
	    .range([0, width])
	    .padding(0.1);

	const y = d3.scaleLinear()
	    .domain([0, d3.max(data, d => d.value)])
	    .nice()
	    .range([height, 0]);

	const chart = svg.append("g")
	    .attr("transform", `translate(\${margin.left},\${margin.top})`);

	// Each bar starts at the baseline (y=height, height=0) and grows upward.
	chart.append("g")
	    .selectAll("rect")
	    .data(data)
	    .join("rect")
	    .attr("x", d => x(d.label))
	    .attr("y", height)
	    .attr("height", 0)
	    .attr("width", x.bandwidth())
	    .attr("fill", "steelblue")
	    .transition()
	    .duration(800)
	    .delay((d, i) => i * 100)
	    .attr("y", d => y(d.value))
	    .attr("height", d => height - y(d.value));

	chart.append("g")
	    .call(d3.axisLeft(y));

	chart.append("g")
	    .attr("transform", `translate(0,\${height})`)
	    .call(d3.axisBottom(x))
	    .selectAll("text")
	    .attr("transform", "rotate(-45)")
	    .style("text-anchor", "end");
    </script>
</body>
</html>
HTML

	return $html;
}

=head2 render_line_chart

    my $html = $chart->render_line_chart($data);

Generates HTML and JavaScript code to render a line chart. Accepts the following arguments:

=over 4

=item * C<$data> - An array reference containing data points. Each data point should
be an array reference with two elements: the label (string) and the value (numeric).

=back

Returns a string containing the HTML and JavaScript code for the chart.

=head3 Errors

=over 4

=item * Throws C<Data must be an array of arrays> when C<$data> is not an ARRAY reference.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
    }

    Each element of C<$data> is C<[ Str, Num ]>; passing C<undef> or a
    non-arrayref dies.

=head4 Output

    Str -- complete HTML5 document; line chart with C<d3.scalePoint> and C<d3.line()>.

=cut

sub render_line_chart {
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of arrays' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};

	# Generate JSON for data
	my $json_data = _script_json([
		map { { label => $_->[0], value => $_->[1] } } @$data
	]);

	# Generate HTML and D3.js code
	my $html = $self->_preamble();
	$html .= $self->_head();
	$html .= <<"HTML";
<body>
    <h1 style="text-align: center;">@{[ $self->_title_html() ]}</h1>
    <svg id="chart" ${\ $self->_svg_attrs() }></svg>
    <script@{[ $self->_nonce_attr ]}>
	const data = $json_data;

	const svg = d3.select("#chart");
	const margin = { top: 20, right: 30, bottom: 40, left: 40 };
	const width = $self->{width} - margin.left - margin.right;
	const height = $self->{height} - margin.top - margin.bottom;

	const x = d3.scalePoint()
	    .domain(data.map(d => d.label))
	    .range([0, width]);

	const y = d3.scaleLinear()
	    .domain([0, d3.max(data, d => d.value)])
	    .nice()
	    .range([height, 0]);

	const chart = svg.append("g")
	    .attr("transform", `translate(\${margin.left},\${margin.top})`);

	// Draw line
	const line = d3.line()
	    .x(d => x(d.label))
	    .y(d => y(d.value));

	chart.append("path")
	    .datum(data)
	    .attr("fill", "none")
	    .attr("stroke", "steelblue")
	    .attr("stroke-width", 2)
	    .attr("d", line);

	// Add points to the line
	chart.selectAll("circle")
	    .data(data)
	    .join("circle")
	    .attr("cx", d => x(d.label))
	    .attr("cy", d => y(d.value))
	    .attr("r", 4)
	    .attr("fill", "steelblue");

	// Add axes
	chart.append("g")
	    .call(d3.axisLeft(y));

	chart.append("g")
	    .attr("transform", `translate(0,\${height})`)
	    .call(d3.axisBottom(x))
	    .selectAll("text")
	    .attr("transform", "rotate(-45)")
	    .style("text-anchor", "end");
    </script>
</body>
</html>
HTML

	return $html;
}

=head2 render_animated_line_chart

    my $html = $chart->render_animated_line_chart($data);

Generates HTML and JavaScript code to render a line chart where the line
draws itself from left to right on page load, followed by each data-point
circle fading in once the line is complete.
Accepts the following arguments:

=over 4

=item * C<$data> - An array reference of data points.  Each data point is an
array reference with two elements: the label (string) and the value (numeric).

=back

Returns a string containing the complete HTML5 document.

=head3 Errors

=over 4

=item * Throws C<Data must be an array of arrays> when C<$data> is not an ARRAY reference.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
    }

    Each element of C<$data> is C<[ Str, Num ]>; passing C<undef> or a
    non-arrayref dies.

=head4 Output

    Str -- complete HTML5 document; the line path animates via
           C<stroke-dashoffset> with C<d3.easeLinear>; data-point circles
           fade in with C<opacity> after the line transition completes.

=cut

sub render_animated_line_chart {
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of arrays' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};

	my $json_data = _script_json([
		map { { label => $_->[0], value => $_->[1] } } @$data
	]);

	my $html = $self->_preamble();
	$html .= $self->_head();
	$html .= <<"HTML";
<body>
    <h1 style="text-align: center;">@{[ $self->_title_html() ]}</h1>
    <svg id="chart" ${\ $self->_svg_attrs() }></svg>
    <script@{[ $self->_nonce_attr ]}>
	const data = $json_data;

	const svg = d3.select("#chart");
	const margin = { top: 20, right: 30, bottom: 40, left: 40 };
	const width = $self->{width} - margin.left - margin.right;
	const height = $self->{height} - margin.top - margin.bottom;

	const x = d3.scalePoint()
	    .domain(data.map(d => d.label))
	    .range([0, width]);

	const y = d3.scaleLinear()
	    .domain([0, d3.max(data, d => d.value)])
	    .nice()
	    .range([height, 0]);

	const chart = svg.append("g")
	    .attr("transform", `translate(\${margin.left},\${margin.top})`);

	const line = d3.line()
	    .x(d => x(d.label))
	    .y(d => y(d.value));

	// Animate the line drawing left-to-right using stroke-dashoffset.
	const path = chart.append("path")
	    .datum(data)
	    .attr("fill", "none")
	    .attr("stroke", "steelblue")
	    .attr("stroke-width", 2)
	    .attr("d", line);

	const totalLength = path.node().getTotalLength();

	path
	    .attr("stroke-dasharray", totalLength)
	    .attr("stroke-dashoffset", totalLength)
	    .transition()
	    .duration(1500)
	    .ease(d3.easeLinear)
	    .attr("stroke-dashoffset", 0);

	// Data-point circles fade in after the line finishes.
	chart.selectAll("circle")
	    .data(data)
	    .join("circle")
	    .attr("cx", d => x(d.label))
	    .attr("cy", d => y(d.value))
	    .attr("r", 4)
	    .attr("fill", "steelblue")
	    .attr("opacity", 0)
	    .transition()
	    .delay(1500)
	    .duration(300)
	    .attr("opacity", 1);

	chart.append("g")
	    .call(d3.axisLeft(y));

	chart.append("g")
	    .attr("transform", `translate(0,\${height})`)
	    .call(d3.axisBottom(x))
	    .selectAll("text")
	    .attr("transform", "rotate(-45)")
	    .style("text-anchor", "end");
    </script>
</body>
</html>
HTML

	return $html;
}

=head2 render_pie_chart

    my $html = $chart->render_pie_chart($data);
    my $html = $chart->render_pie_chart($data, { separator => ':' });

Generates HTML and JavaScript code to render a pie chart.
Each slice is coloured with the ten hex values of C<d3.schemeCategory10>,
inlined into the page rather than read from D3's own palette (see L</palette>);
percentage labels appear inside each slice and a colour legend is shown to the
right of the pie.
Accepts the following arguments:

=over 4

=item * C<$data> - An array reference of data points.  Each data point is an
array reference with two elements: the label (string) and the value (numeric).

=item * C<%opts> - Optional hashref of options.

=over 8

=item * C<separator> (string, default C<'/'>) - Character shown between the
label and value in the SVG legend.

=back

=back

Returns a string containing the complete HTML5 document.

=head3 Errors

=over 4

=item * Throws C<Data is not optional> when C<$data> is C<undef>.

=item * Throws C<Data must be an array of arrays> when C<$data> is not an ARRAY reference.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => {
		type => 'arrayref',
		element_type => [ 'string', 'number' ]
	},
        opts => { type => 'hashref', optional => 1, default => {} },
    }

    Each element of C<$data> is C<[ Str, Num ]>; passing C<undef> or a
    non-arrayref dies.
    Recognised C<opts> key: C<separator> (string, default C<'/'>)
    - character shown between label and value in the SVG legend.

=head4 Output

    Str -- complete HTML5 document; pie rendered with C<d3.pie()> and
           C<d3.arc()>; slices coloured with category10's hex values,
           inlined; percentage label inside each slice; legend to the right.

=cut

sub render_pie_chart {
	my $self  = shift;
	my $first = @_ ? $_[0] : undef;
	my $raw   = Params::Get::get_params('data', \@_) // {};
	if (!defined($raw->{data})) {
		die(defined($first) ? 'Data must be an array of arrays' : 'Data is not optional');
	}
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};
	my $opts = {%$raw}; delete $opts->{data};

	my $separator = _js_any_string($opts->{separator} // '/');

	my $json_data = _script_json([
		map { { label => $_->[0], value => $_->[1] } } @$data
	]);

	my $html = $self->_preamble();
	$html .= $self->_head();
	$html .= <<"HTML";
<body>
    <h1 style="text-align: center;">@{[ $self->_title_html() ]}</h1>
    <svg id="chart" ${\ $self->_svg_attrs() }></svg>
    <script@{[ $self->_nonce_attr ]}>
	const data = $json_data;

	const width = $self->{width};
	const height = $self->{height};
	const radius = Math.min(width, height) / 2 - 40;

	const color = d3.scaleOrdinal($CATEGORY10_JS);

	const pie = d3.pie()
	    .sort(null)
	    .value(d => d.value);

	const arc = d3.arc()
	    .innerRadius(0)
	    .outerRadius(radius);

	const labelArc = d3.arc()
	    .innerRadius(radius * 0.65)
	    .outerRadius(radius * 0.65);

	const total = d3.sum(data, d => d.value);

	const svg = d3.select("#chart");

	const pieGroup = svg.append("g")
	    .attr("transform", `translate(\${width * 0.45},\${height / 2})`);

	const arcs = pieGroup.selectAll(".arc")
	    .data(pie(data))
	    .join("g")
	    .attr("class", "arc");

	arcs.append("path")
	    .attr("d", arc)
	    .attr("fill", d => color(d.data.label))
	    .attr("stroke", "white")
	    .style("stroke-width", "2px");

	arcs.append("text")
	    .attr("transform", d => `translate(\${labelArc.centroid(d)})`)
	    .attr("text-anchor", "middle")
	    .attr("font-size", "11px")
	    .attr("fill", "white")
	    .attr("pointer-events", "none")
	    .text(d => Math.round(d.data.value / total * 100) + "%");

	// Legend
	const legend = svg.append("g")
	    .attr("transform", `translate(\${width * 0.72},\${(height - data.length * 22) / 2})`);

	legend.selectAll("rect")
	    .data(pie(data))
	    .join("rect")
	    .attr("x", 0)
	    .attr("y", (d, i) => i * 22)
	    .attr("width", 14)
	    .attr("height", 14)
	    .attr("fill", d => color(d.data.label));

	legend.selectAll("text")
	    .data(pie(data))
	    .join("text")
	    .attr("x", 20)
	    .attr("y", (d, i) => i * 22 + 11)
	    .attr("font-size", "12px")
	    .text(d => `\${d.data.label} $separator \${d.data.value}`);
    </script>
</body>
</html>
HTML

	return $html;
}

=head2 render_animated_pie_chart

    my $html = $chart->render_animated_pie_chart($data);
    my $html = $chart->render_animated_pie_chart($data, { separator => ':' });

Generates HTML and JavaScript code to render an animated pie chart where each
slice fans out from zero angle on page load using C<attrTween> and
C<d3.interpolate>.  Percentage labels fade in once all slices are drawn.
Accepts the following arguments:

=over 4

=item * C<$data> - An array reference of data points.  Each data point is an
array reference with two elements: the label (string) and the value (numeric).

=item * C<%opts> - Optional hashref of options.

=over 8

=item * C<separator> (string, default C<'/'>) - Character shown between the
label and value in the SVG legend.

=back

=back

Returns a string containing the complete HTML5 document.

=head3 Errors

=over 4

=item * Throws C<Data is not optional> when C<$data> is C<undef>.

=item * Throws C<Data must be an array of arrays> when C<$data> is not an ARRAY reference.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => {
		type => 'arrayref',
		element_type => [ 'string', 'number' ]
	},
        opts => { type => 'hashref', optional => 1, default => {} },
    }

    Each element of C<$data> is C<[ Str, Num ]>; passing C<undef> or a
    non-arrayref dies.
    Recognised C<opts> key: C<separator> (string, default C<'/'>)
    - character shown between label and value in the SVG legend.

=head4 Output

    Str -- complete HTML5 document; slices animate via C<attrTween> with
           C<d3.interpolate> (1000 ms); percentage labels fade in afterwards.

=cut

sub render_animated_pie_chart {
	my $self  = shift;
	my $first = @_ ? $_[0] : undef;
	my $raw   = Params::Get::get_params('data', \@_) // {};
	if (!defined($raw->{data})) {
		die(defined($first) ? 'Data must be an array of arrays' : 'Data is not optional');
	}
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};
	my $opts = {%$raw}; delete $opts->{data};

	my $separator = _js_any_string($opts->{separator} // '/');

	my $json_data = _script_json([
		map { { label => $_->[0], value => $_->[1] } } @$data
	]);

	my $html = $self->_preamble();
	$html .= $self->_head();
	$html .= <<"HTML";
<body>
    <h1 style="text-align: center;">@{[ $self->_title_html() ]}</h1>
    <svg id="chart" ${\ $self->_svg_attrs() }></svg>
    <script@{[ $self->_nonce_attr ]}>
	const data = $json_data;

	const width = $self->{width};
	const height = $self->{height};
	const radius = Math.min(width, height) / 2 - 40;

	const color = d3.scaleOrdinal($CATEGORY10_JS);

	const pie = d3.pie()
	    .sort(null)
	    .value(d => d.value);

	const arc = d3.arc()
	    .innerRadius(0)
	    .outerRadius(radius);

	const labelArc = d3.arc()
	    .innerRadius(radius * 0.65)
	    .outerRadius(radius * 0.65);

	const total = d3.sum(data, d => d.value);

	const svg = d3.select("#chart");

	const pieGroup = svg.append("g")
	    .attr("transform", `translate(\${width * 0.45},\${height / 2})`);

	const arcs = pieGroup.selectAll(".arc")
	    .data(pie(data))
	    .join("g")
	    .attr("class", "arc");

	// Each slice fans out from zero angle using attrTween.
	arcs.append("path")
	    .attr("fill", d => color(d.data.label))
	    .attr("stroke", "white")
	    .style("stroke-width", "2px")
	    .transition()
	    .duration(1000)
	    .attrTween("d", function(d) {
		const i = d3.interpolate({ startAngle: 0, endAngle: 0 }, d);
		return t => arc(i(t));
	    });

	// Percentage labels fade in after slices finish drawing.
	arcs.append("text")
	    .attr("transform", d => `translate(\${labelArc.centroid(d)})`)
	    .attr("text-anchor", "middle")
	    .attr("font-size", "11px")
	    .attr("fill", "white")
	    .attr("pointer-events", "none")
	    .attr("opacity", 0)
	    .text(d => Math.round(d.data.value / total * 100) + "%")
	    .transition()
	    .delay(1000)
	    .duration(300)
	    .attr("opacity", 1);

	// Legend
	const legend = svg.append("g")
	    .attr("transform", `translate(\${width * 0.72},\${(height - data.length * 22) / 2})`);

	legend.selectAll("rect")
	    .data(pie(data))
	    .join("rect")
	    .attr("x", 0)
	    .attr("y", (d, i) => i * 22)
	    .attr("width", 14)
	    .attr("height", 14)
	    .attr("fill", d => color(d.data.label));

	legend.selectAll("text")
	    .data(pie(data))
	    .join("text")
	    .attr("x", 20)
	    .attr("y", (d, i) => i * 22 + 11)
	    .attr("font-size", "12px")
	    .text(d => `\${d.data.label} $separator \${d.data.value}`);
    </script>
</body>
</html>
HTML

	return $html;
}

=head2 render_pie_chart_snippet

    my $fragment = $chart->render_pie_chart_snippet(\@slices);
    my $fragment = $chart->render_pie_chart_snippet(\@slices, \%opts);
    # $fragment->{svg_id} - always 'pie_chart'
    # $fragment->{html}   - embeddable fragment; caller must load D3 v7

Generates an embeddable pie or donut chart fragment for use in existing HTML
layouts.  Returns C<{ svg_id =E<gt> 'pie_chart', html =E<gt> Str }>.  The
caller is responsible for loading D3 v7 before embedding the fragment.

=head3 Data format

Each element of C<\@slices> is C<[$label, $value]> or C<[$label, $value, \%extra]>.
Negative values are silently converted to their absolute value.  Zero-value
slices are silently omitted.  C<\%extra> key/value pairs are shown as
additional rows in the hover tooltip.

=head3 Options (C<\%opts>)

=over 4

=item * C<animated> (bool, default 0) - fan slices in from arc-length 0 on
first render using C<attrTween> / C<d3.easeBackOut> (800 ms, staggered).
Respects C<prefers-reduced-motion>.

=item * C<donut> (bool, default 0) - render as a donut chart (inner radius
38% of outer radius); the total sum appears in the centre hole.

=item * C<sort_slices> (string, default C<'none'>) - C<'value'> for
largest-first, C<'label'> for alphabetical, C<'none'> for input order.

=item * C<max_slices> (int, default 0) - when E<gt> 0, only the top N-1
slices are shown individually; the rest are collapsed into an C<"Other"> slice.

=item * C<legend> (bool, default 1) - render an HTML legend panel beside the chart.

=item * C<color_scheme> (string, default C<'tableau10'>) - D3 categorical
colour scheme.  Supported: C<tableau10>, C<category10>, C<set2>, C<set3>,
C<paired> - the names C<categorical_schemes()> returns, whose colours C<palette()>
makes available to Perl.

=item * C<separator> (string, default C<'/'>) - Character shown between the
label and value in each legend entry (e.g. C<'/'> produces
C<Label / 12.34 (42.0%)>, C<':'> produces C<Label : 12.34 (42.0%)>).

=back

=head3 Errors

=over 4

=item * Throws C<Data must be an array of arrays> when C<\@slices> is not an ARRAY reference.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
        opts => { type => 'hashref', optional => 1, default => {} },
    }

    Each element of C<$data> is C<[ Str, Num ]> or C<[ Str, Num, HashRef ]>;
    passing C<undef> or a non-arrayref dies.
    Recognised C<opts> keys: C<animated> (boolean, default C<0>),
    C<donut> (boolean, default C<0>), C<sort_slices> (string: C<'value'>,
    C<'label'>, or C<'none'>; default C<'none'>), C<max_slices> (integer,
    default C<0>), C<legend> (boolean, default C<1>),
    C<color_scheme> (string, default C<'tableau10'>),
    C<separator> (string, default C<'/'> - shown between label and value in
    legend entries).

=head4 Output

    HashRef -- C<{ svg_id =E<gt> 'pie_chart', html =E<gt> Str }>;
               embeddable fragment; no DOCTYPE, no page shell, no D3 CDN tag.

=cut

sub render_pie_chart_snippet {
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of arrays' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};
	my $opts = {%$raw}; delete $opts->{data};

	my $animated     = $opts->{animated}    ? 1 : 0;
	my $donut        = $opts->{donut}       ? 1 : 0;
	my $sort_slices  = $opts->{sort_slices} // 'none';
	my $max_slices   = int($opts->{max_slices} // 0);
	my $show_legend  = exists $opts->{legend} ? ($opts->{legend} ? 1 : 0) : 1;
	my $color_scheme = _scheme_name($opts->{color_scheme});
	my $separator    = _js_any_string($opts->{separator} // '/');
	my $schemes_js = $self->_schemes_js('const');
	my $default_js = _default_scheme_js();

	# Normalise: absolute values, drop zeros, pull optional extra hashref
	my @slices;
	for my $pt (@$data) {
		my $val = abs($pt->[1] // 0);
		next if $val == 0;
		my %s = (label => $pt->[0], value => $val);
		$s{extra} = $pt->[2] if ref($pt->[2]) eq 'HASH';
		push @slices, \%s;
	}

	# Sort before max_slices so the "top N" is stable
	if ($sort_slices eq 'value') {
		@slices = sort { $b->{value} <=> $a->{value} } @slices;
	} elsif ($sort_slices eq 'label') {
		@slices = sort { $a->{label} cmp $b->{label} } @slices;
	}

	# Collapse tail into "Other"
	if ($max_slices >= 2 && scalar(@slices) > $max_slices) {
		my @by_val = sort { $b->{value} <=> $a->{value} } @slices;
		my @top    = @by_val[0 .. $max_slices - 2];
		my $other  = 0;
		$other += $_->{value} for @by_val[$max_slices - 1 .. $#by_val];
		push @top, { label => 'Other', value => $other };
		@slices = @top;
	}

	my $json_data = _script_json(\@slices);

	my $svg_id   = _chart_id($opts->{id}) // 'pie_chart';
	my $tip_id   = $svg_id . '_tip';
	my $leg_id   = $svg_id . '_legend';
	my $wrap_id  = $svg_id . '_wrap';
	my $width    = $self->{width};
	my $height   = $self->{height};
	my $svg_attrs = ($opts->{responsive} // $self->{responsive})
		? qq{viewBox="0 0 $width $height" width="100%"}
		: qq{width="$width" height="$height"};

	my $inner_radius_js = $donut ? 'radius * 0.38' : '0';

	# Animation initialisation (empty when not animated)
	my $anim_init_js = $animated
		? 'var noAnim = window.matchMedia("(prefers-reduced-motion: reduce)").matches;' . "\n" .
		  "    let initialDrawDone = false;\n"
		: '';

	# Legend fade-in as part of the animation block
	my $legend_anim_js = ($animated && $show_legend) ? <<"LANIM" : '';
        d3.select("#$leg_id")
            .style("opacity", 0)
            .transition()
            .delay(data.length * 60 + 100)
            .duration(300)
            .style("opacity", 1);
LANIM

	# Path drawing code — animated vs plain
	my $anim_draw_js;
	if ($animated) {
		$anim_draw_js = <<"ANIM_DRAW";
    if (!initialDrawDone && !noAnim) {
        paths.attr("d", arc({ startAngle: 0, endAngle: 0 }))
            .transition()
            .duration(800)
            .ease(d3.easeBackOut.overshoot(1.2))
            .delay((d, i) => Math.min(i * 60, 300))
            .attrTween("d", function(d) {
                var interp = d3.interpolate({ startAngle: 0, endAngle: 0 }, d);
                return function(t) { return arc(interp(t)); };
            });
$legend_anim_js        initialDrawDone = true;
    } else {
        paths.attr("d", arc);
    }
ANIM_DRAW
	} else {
		$anim_draw_js = "    paths.attr(\"d\", arc);\n";
	}

	# Centre label in donut hole
	my $donut_center_js = $donut ? <<'DONUT' : '';
    pieGroup.append("text")
        .attr("text-anchor", "middle")
        .attr("dominant-baseline", "middle")
        .attr("font-size", "16px")
        .attr("font-weight", "bold")
        .text(fmt(total));
DONUT

	# HTML legend panel — built by D3 against the legend div
	# Single-quote heredoc so JS template-literal ${...} is preserved verbatim
	my $legend_section_js = $show_legend ? <<"LEGEND_JS" : '';
    d3.select("#$leg_id")
        .selectAll(".bi-pie-legend-entry")
        .data(pieSlices)
        .join("div")
        .attr("class", "bi-pie-legend-entry")
        .attr("data-slice-index", (d, i) => i)
        .html((d, i) => {
            const pct = (d.data.value / total * 100).toFixed(1);
            const sw = '<span class="bi-pie-swatch" style="background:' + color(d.data.label) + '"></span>';
            // The entry is markup, for the swatch, so the label and the
            // separator are escaped: both are the caller's text.
            return sw + ' ' + esc(d.data.label) + ' ' + esc('$separator') + ' ' + fmt(d.data.value) + ' (' + pct + '%)';
        });
LEGEND_JS

	my $legend_div_html = $show_legend
		? qq(    <div id="$leg_id" class="bi-pie-legend"></div>\n)
		: '';

	my $html = <<"HTML";
<style>
    #$wrap_id {
	display: flex;
	flex-wrap: wrap;
	align-items: center;
    }
    .bi-pie-legend {
	padding-left: 16px;
	font-size: 13px;
    }
    .bi-pie-legend-entry {
	margin: 4px 0;
	white-space: nowrap;
    }
    .bi-pie-swatch {
	display: inline-block;
	width: 12px;
	height: 12px;
	border-radius: 2px;
	vertical-align: middle;
	margin-right: 4px;
    }
    .bi-pie-tooltip {
	position: absolute;
	background: rgba(255,255,255,0.95);
	border: 1px solid #ccc;
	border-radius: 4px;
	padding: 6px 10px;
	font-size: 12px;
	pointer-events: none;
	display: none;
	line-height: 1.6;
    }
</style>
<div id="$wrap_id">
    <svg id="$svg_id" $svg_attrs></svg>
$legend_div_html</div>
<div class="bi-pie-tooltip" id="$tip_id"></div>
<script@{[ $self->_nonce_attr ]}>
    const data = $json_data;

    function esc(s) {
        return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    }

    $schemes_js
    const color = d3.scaleOrdinal(SCHEMES['$color_scheme'] || $default_js)
        .domain(data.map(d => d.label));

    const width  = $width;
    const height = $height;
    const radius = Math.min(width, height) / 2 - 40;
    const innerRadius = $inner_radius_js;

    const arc      = d3.arc().innerRadius(innerRadius).outerRadius(radius);
    const labelArc = d3.arc().innerRadius(radius * 0.7).outerRadius(radius * 0.7);

    const pie = d3.pie().sort(null).value(d => d.value);
    const pieSlices = pie(data);

    const total = d3.sum(data, d => d.value);
    const fmt   = d3.format(",.2f");

    $anim_init_js
    const svg     = d3.select("#$svg_id");
    const tooltip = d3.select("#$tip_id");

    const pieGroup = svg.append("g")
        .attr("transform", \`translate(\${$width * 0.5},\${$height / 2})\`);

    const arcs = pieGroup.selectAll(".arc")
        .data(pieSlices)
        .join("g")
        .attr("class", "arc");

    const paths = arcs.append("path")
        .attr("fill", d => color(d.data.label))
        .attr("stroke", "white")
        .style("stroke-width", "2px")
        .attr("data-label", d => d.data.label)
        .attr("data-value", d => d.data.value)
        .on("mouseover", function(event, d) {
            const pct = (d.data.value / total * 100).toFixed(1);
            let tip = "<b>" + esc(d.data.label) + "<\\/b><br>" +
                      fmt(d.data.value) + " (" + pct + "%)";
            if (d.data.extra) {
                Object.entries(d.data.extra).forEach(([k, v]) => {
                    tip += "<br>" + esc(k) + ": " + esc(v);
                });
            }
            tooltip.html(tip)
                   .style("display", "block")
                   .style("left", (event.pageX + 12) + "px")
                   .style("top",  (event.pageY - 24) + "px");
        })
        .on("mousemove", function(event) {
            tooltip.style("left", (event.pageX + 12) + "px")
                   .style("top",  (event.pageY - 24) + "px");
        })
        .on("mouseout", function() {
            tooltip.style("display", "none");
        });

$anim_draw_js
$donut_center_js
$legend_section_js</script>
HTML

	return { svg_id => $svg_id, html => $html };
}

=head2 render_heatmap_snippet

    my $fragment = $chart->render_heatmap_snippet(\@triples);
    my $fragment = $chart->render_heatmap_snippet(\@triples, \%opts);
    # $fragment->{svg_id} - always 'heatmap'
    # $fragment->{html}   - embeddable fragment; caller must load D3 v7

Generates an embeddable grid heatmap for use in existing HTML layouts.
Each cell sits at the intersection of an X-axis label and a Y-axis label;
its colour encodes the cell's numeric value using a sequential D3 colour
scale.  Returns C<{ svg_id =E<gt> 'heatmap', html =E<gt> Str }>.  The
caller is responsible for loading D3 v7 before embedding the fragment.

The column names run along the top.  When one is wider than its column
they are drawn at 45 degrees, rising to the right, and the plot gives up
as much room above and to the right as they need (it keeps at least 40% of
its height and width).

=head3 Data format

Each element of C<\@triples> is C<[$x_label, $y_label, $value]>.
C<$value> must be numeric or C<undef> (C<undef> rows are silently
skipped).  Zero is a valid value and maps to the lightest cell colour.
The caller is responsible for any aggregation: if multiple triples share
the same (x_label, y_label) pair, the last one wins.

=head3 Options (C<\%opts>)

=over 4

=item * C<color_scheme> (string, default C<'YlOrRd'>) - D3 sequential
colour scheme.  Supported: C<YlOrRd>, C<Blues>, C<Greens>, C<Purples>,
C<RdPu>, C<YlGnBu>.

=item * C<x_label> (string, default C<''>) - Axis title below the X axis.
The value is JavaScript-escaped (backslash, double-quote, newline, carriage
return, C<E<lt>>) before being embedded in the page; other characters are taken
literally.

=item * C<y_label> (string, default C<''>) - Axis title left of the Y axis.
Same JS-escaping as C<x_label> applies.

=item * C<val_label> (string, default C<'Value'>) - Tooltip value label.
Same JS-escaping as C<x_label> applies.

=item * C<show_values> (bool, default 0) - Print value inside each cell.
Auto-suppressed when any cell is narrower than 28 px.

=item * C<cell_padding> (int 0-8, default 2) - Gap in pixels between cells.

=item * C<legend> (bool, default 1) - Render a colour-scale legend bar.

=item * C<animated> (bool, default 0) - Fade cells in on first load.
Respects C<prefers-reduced-motion>.

=back

=head3 Errors

=over 4

=item * Dies with C<Data must be an array of arrays> when C<\@triples>
is not an ARRAY reference.

=item * Dies with C<Each data point must be an array reference> when a
triple element is not an arrayref.

=item * Dies with C<Each data point must have at least 3 elements> when
a triple has fewer than 3 elements.

=item * Dies with C<Value must be numeric> when C<$value> is defined but
not numeric.

=item * Dies with C<Unknown color_scheme: E<lt>nameE<gt>> for an
unsupported C<color_scheme> value.

=item * Dies with C<cell_padding must be between 0 and 8> when
C<cell_padding> is outside the valid range.

=back

=head3 Side Effects

Appends a tooltip C<div> to the page when the fragment is rendered in
the browser.

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
        opts => { type => 'hashref', optional => 1, default => {} },
    }

    Each element of C<$data> is C<[ Str, Str, Num|undef ]>.
    Recognised C<opts> keys: C<color_scheme> (string, default C<'YlOrRd'>),
    C<x_label> (string, default C<''>), C<y_label> (string, default C<''>),
    C<val_label> (string, default C<'Value'>), C<show_values> (boolean,
    default C<0>), C<cell_padding> (integer 0-8, default C<2>),
    C<legend> (boolean, default C<1>), C<animated> (boolean, default C<0>).

=head4 Output

    HashRef -- C<{ svg_id =E<gt> 'heatmap', html =E<gt> Str }>;
               embeddable fragment; no DOCTYPE, no page shell, no D3 CDN tag.

=cut

sub render_heatmap_snippet {
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of arrays' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};
	my $opts = {%$raw}; delete $opts->{data};

	my $color_scheme = $opts->{color_scheme} // 'YlOrRd';
	die "Unknown color_scheme: $color_scheme"
		unless exists $SEQUENTIAL_SCHEMES{$color_scheme};
	my $d3_interpolator = $SEQUENTIAL_SCHEMES{$color_scheme};

	my $cell_padding = defined($opts->{cell_padding}) ? int($opts->{cell_padding}) : 2;
	die 'cell_padding must be between 0 and 8'
		unless $cell_padding >= 0 && $cell_padding <= 8;

	my $x_label    = $opts->{x_label}    // '';
	my $y_label    = $opts->{y_label}    // '';
	my $val_label  = $opts->{val_label}  // 'Value';
	my $show_values = $opts->{show_values} ? 1 : 0;
	my $legend     = exists $opts->{legend} ? ($opts->{legend} ? 1 : 0) : 1;
	my $animated   = $opts->{animated}   ? 1 : 0;

	my @triples;
	for my $pt (@$data) {
		die 'Each data point must be an array reference'
			unless ref($pt) eq 'ARRAY';
		die 'Each data point must have at least 3 elements'
			unless scalar(@$pt) >= 3;
		next unless defined $pt->[2];
		die 'Value must be numeric' unless looks_like_number($pt->[2]);
		push @triples, { x => $pt->[0], y => $pt->[1], v => $pt->[2] + 0 };
	}

	my $json_data = _script_json(\@triples);

	# encode_json only accepts refs; escape label strings manually for JS
	my ($x_label_esc, $y_label_esc, $val_label_esc) = map { _js_string($_) } ($x_label, $y_label, $val_label);

	my $svg_id = _chart_id($opts->{id}) // 'heatmap';
	my $tip_id = $svg_id . '_tip';

	my $width  = $self->{width};
	my $height = $self->{height};
	my $svg_attrs = ($opts->{responsive} // $self->{responsive})
		? qq{viewBox="0 0 $width $height" width="100%"}
		: qq{width="$width" height="$height"};

	my $margin_top    = 30;
	my $margin_right  = $legend ? 65 : 20;
	my $margin_bottom = $x_label ? 60 : 40;
	my $margin_left   = $y_label ? 80 : 60;
	my $inner_w = $width  - $margin_left - $margin_right;
	my $inner_h = $height - $margin_top  - $margin_bottom;

	my $anim_block = $animated ? <<"ANIM" : '';
    var noAnim = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (!noAnim) {
        cellGs.attr("opacity", 0)
            .transition()
            .duration(300)
            .delay(function(d) { return yMap.get(d.y) * 50; })
            .attr("opacity", 1);
    }
ANIM

	my $legend_block = $legend ? <<"LEGBLOCK" : '';
    {
        var defs = svg.append("defs");
        var lgId = "heatmap-lg";
        var lg = defs.append("linearGradient")
            .attr("id", lgId)
            .attr("x1", "0").attr("y1", "1")
            .attr("x2", "0").attr("y2", "0");
        for (var i = 0; i <= 6; i++) {
            lg.append("stop")
                .attr("offset", (i / 6 * 100) + "%")
                .attr("stop-color", colorScale(maxV * i / 6));
        }
        var lgX = margin.left + innerW + 15;
        var lgBarH = Math.min(innerH, 150);
        var lgBarY = margin.top + (innerH - lgBarH) / 2;
        svg.append("rect")
            .attr("x", lgX)
            .attr("y", lgBarY)
            .attr("width", 12)
            .attr("height", lgBarH)
            .attr("fill", "url(#" + lgId + ")");
        var lgScale = d3.scaleLinear().domain([0, maxV]).range([lgBarH, 0]);
        svg.append("g")
            .attr("transform", "translate(" + (lgX + 12) + "," + lgBarY + ")")
            .call(d3.axisRight(lgScale).ticks(4));
    }
LEGBLOCK

	my $html = <<"HTML";
<style>
    #$svg_id { display: block; }
    #$tip_id {
	position: absolute;
	background: rgba(255,255,255,0.95);
	border: 1px solid #ccc;
	border-radius: 4px;
	padding: 6px 10px;
	font-size: 12px;
	pointer-events: none;
	display: none;
	line-height: 1.6;
    }
    .hm-cell-text {
	font-size: 10px;
	fill: #222;
	pointer-events: none;
	text-anchor: middle;
	dominant-baseline: middle;
    }
</style>
<svg id="$svg_id" $svg_attrs></svg>
<div id="$tip_id"></div>
<script@{[ $self->_nonce_attr ]}>
(function() {
    var data = $json_data;
    var cellPad = $cell_padding;
    var showVals0 = $show_values;
    var xLabelStr = "$x_label_esc";
    var yLabelStr = "$y_label_esc";
    var valLabelStr = "$val_label_esc";
    var margin = { top: $margin_top, right: $margin_right, bottom: $margin_bottom, left: $margin_left };
    var innerW = $inner_w;
    var innerH = $inner_h;

    function esc(s) {
        return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    }

    var xMap = new Map(), yMap = new Map();
    data.forEach(function(d) {
        if (!xMap.has(d.x)) xMap.set(d.x, xMap.size);
        if (!yMap.has(d.y)) yMap.set(d.y, yMap.size);
    });
    var xLabels = Array.from(xMap.keys());
    var yLabels = Array.from(yMap.keys());

    // Room for the row names: the widest is measured, and the left margin
    // widened by taking from the plot (which keeps at least 40% of the
    // width), so the names and the axis title do not run off the left edge.
    (function() {
        var probe = d3.select("#$svg_id").append("g").attr("class", "hm-y-axis")
            .call(d3.axisLeft(d3.scaleBand().domain(yLabels).range([0, innerH])).tickSize(0));
        var widest = 0;
        try { widest = probe.node().getBBox().width; } catch (e) { widest = 0; }
        probe.remove();
        var want  = Math.ceil(widest) + 8 + (yLabelStr ? 22 : 0);
        var spare = Math.max(0, innerW - 0.4 * $width);
        var grow  = Math.min(Math.max(0, want - margin.left), spare);
        margin.left += grow;
        innerW      -= grow;
    })();

    // Column names along the top that are wider than their column run into
    // each other: the widest is measured, and when one does not fit they are
    // drawn at 45 degrees, rising to the right.  The top margin is widened
    // for them, taking from the plot (which keeps at least 40% of the
    // height), and the right margin for the last one's reach.
    var rotateX = false;
    (function() {
        var probe = d3.select("#$svg_id").append("g").attr("class", "hm-x-axis")
            .call(d3.axisTop(d3.scaleBand().domain(xLabels).range([0, innerW])).tickSize(0));
        var widest = 0;
        probe.selectAll("text").each(function() {
            try { widest = Math.max(widest, this.getComputedTextLength()); } catch (e) { }
        });
        probe.remove();
        var step = xLabels.length ? innerW / xLabels.length : innerW;
        if (widest + 4 <= step) return;
        rotateX = true;
        var reach   = Math.ceil(widest * Math.SQRT1_2);
        var growTop = Math.min(Math.max(0, reach + 12 - margin.top), Math.max(0, innerH - 0.4 * $height));
        margin.top += growTop;
        innerH     -= growTop;
        var growRight = Math.min(Math.max(0, reach + 8 - step / 2 - margin.right), Math.max(0, innerW - 0.4 * $width));
        margin.right += growRight;
        innerW       -= growRight;
    })();

    var maxV = d3.max(data, function(d) { return d.v; }) || 0;
    var colorScale = d3.scaleSequential($d3_interpolator)
        .domain(maxV === 0 ? [0, 1] : [0, maxV]);

    var xPad = Math.min(cellPad / Math.max(1, innerW / Math.max(1, xLabels.length)), 0.4);
    var yPad = Math.min(cellPad / Math.max(1, innerH / Math.max(1, yLabels.length)), 0.4);

    var xScale = d3.scaleBand().domain(xLabels).range([0, innerW]).paddingInner(xPad);
    var yScale = d3.scaleBand().domain(yLabels).range([0, innerH]).paddingInner(yPad);

    var showVals = showVals0 && xScale.bandwidth() >= 28 && yScale.bandwidth() >= 28;

    var svg = d3.select("#$svg_id");
    var g = svg.append("g")
        .attr("transform", "translate(" + margin.left + "," + margin.top + ")");

    var xAxisG = g.append("g").attr("class", "hm-x-axis")
        .call(d3.axisTop(xScale).tickSize(0))
        .call(function(a) { a.select(".domain").remove(); });
    if (rotateX) xAxisG.selectAll("text").attr("transform", "rotate(-45)").style("text-anchor", "start");
    var yAxisG = g.append("g").attr("class", "hm-y-axis")
        .call(d3.axisLeft(yScale).tickSize(0))
        .call(function(a) { a.select(".domain").remove(); });

    if (xLabelStr) {
        svg.append("text")
            .attr("x", margin.left + innerW / 2)
            .attr("y", $height - 4)
            .attr("text-anchor", "middle")
            .attr("font-size", "12px")
            .text(xLabelStr);
    }
    if (yLabelStr) {
        // Turned a quarter, the text's y is across the page and it is drawn
        // to the left of it: so it goes left of the widest row name, which
        // can reach past the margin, rather than over it.
        svg.append("text")
            .attr("transform", "rotate(-90)")
            .attr("x", -(margin.top + innerH / 2))
            .attr("y", Math.min(14, margin.left + (function(){ try { return yAxisG.node().getBBox().x; } catch (e) { return 0; } })() - 6))
            .attr("text-anchor", "middle")
            .attr("font-size", "12px")
            .text(yLabelStr);
    }

    var tip = d3.select("#$tip_id");

    var gridMap = new Map();
    data.forEach(function(d) { gridMap.set(d.x + "\\t" + d.y, d); });
    var cells = Array.from(gridMap.values());

    var cellGs = g.selectAll(".hm-cell")
        .data(cells)
        .join("g")
        .attr("class", "hm-cell")
        .attr("transform", function(d) {
            return "translate(" + xScale(d.x) + "," + yScale(d.y) + ")";
        });

    cellGs.append("rect")
        .attr("width", xScale.bandwidth())
        .attr("height", yScale.bandwidth())
        .attr("fill", function(d) { return colorScale(d.v); })
        .on("mouseover", function(event, d) {
            tip.html("X: " + esc(d.x) + "<br>Y: " + esc(d.y) + "<br>" + esc(valLabelStr) + ": " + d.v.toLocaleString())
               .style("display", "block")
               .style("left", (event.pageX + 12) + "px")
               .style("top",  (event.pageY - 24) + "px");
        })
        .on("mousemove", function(event) {
            tip.style("left", (event.pageX + 12) + "px")
               .style("top",  (event.pageY - 24) + "px");
        })
        .on("mouseout", function() { tip.style("display", "none"); });

    if (showVals) {
        cellGs.append("text")
            .attr("class", "hm-cell-text")
            .attr("x", xScale.bandwidth() / 2)
            .attr("y", yScale.bandwidth() / 2)
            .text(function(d) { return d.v.toLocaleString(); });
    }

$legend_block
$anim_block})();
</script>
HTML

	return { svg_id => $svg_id, html => $html };
}

=head2 render_bar_chart_snippet

    my $result = $chart->render_bar_chart_snippet(\@bars);
    my $result = $chart->render_bar_chart_snippet(\@bars, \%opts);

Generates an embeddable D3.js v7 bar chart fragment.  Returns a hashref
C<{ svg_id =E<gt> 'bar_chart', html =E<gt> $str }> where C<$str> is a
self-contained HTML fragment (no page shell, no D3 CDN tag) that the caller
embeds directly after loading D3.js.  C<$str> is a Perl character string
with the UTF-8 flag set (or pure ASCII when all labels are ASCII).

Each element of C<\@bars> is an array reference:

    [ $label, $value ]
    [ $label, $value, \%extra ]

C<$label> is the category name (string); C<$value> is a non-negative number
(negative values are silently converted to their absolute value); the optional
C<\%extra> hashref supplies additional key/value pairs shown in the hover
tooltip.  Data points with an undefined C<$value> are silently skipped.

=head3 Options (C<\%opts>)

=over 4

=item C<orientation> (string, default C<'vertical'>)

C<'vertical'> draws bars rising from a horizontal category axis.
C<'horizontal'> draws bars extending from a vertical category axis.

=item C<sort_bars> (string, default C<'none'>)

Sort order applied before rendering: C<'value'> sorts descending by bar
height, C<'label'> sorts ascending alphabetically, C<'none'> preserves the
input order.

=item C<max_bars> (integer, default C<0>)

When non-zero, only the first C<max_bars> entries (after any sort) are
rendered; the remaining entries are collapsed into a single C<Other> bar
whose value equals their sum.  Zero means no limit.

=item C<color> (string, default C<'steelblue'>)

Either a CSS colour value (e.g. C<'steelblue'>, C<'#4e79a7'>) applied to all
bars, or the special token C<'categorical'>, which colours each bar
distinctively using D3's Tableau-10 palette.

A value holding anything a CSS colour cannot, such as a quote or C<E<lt>>, is
ignored and the default used.

=item C<show_values> (bool, default C<0>)

When true, the numeric value of each bar is printed above vertical bars or
to the right of horizontal bars.

=item C<animated> (bool, default C<0>)

When true, bars grow from the baseline on page load: vertical bars rise from
the bottom; horizontal bars extend from the left.  An 800 ms D3 transition
with a per-bar stagger up to 100 ms is used.  The animation is suppressed
when C<prefers-reduced-motion> is set in the viewer's OS.

=item C<value_label> (string, default C<'Value'>)

Label shown in the hover tooltip before the numeric value.  The value is
JavaScript-escaped before being embedded in the page.

=item C<x_label> (string, default C<''>)

When non-empty, a text label is rendered below the bottom axis.  The value
is JavaScript-escaped before being embedded in the page.

=back

=head3 Errors

=over 4

=item * Throws C<Data must be an array of arrays> when C<$data> is not an
ARRAY reference.

=item * Throws C<Each data point must be an array reference> when an element
is not an array reference.

=item * Throws C<Each data point must have at least 2 elements> when an
element has fewer than 2 items.

=item * Throws C<Value must be numeric> when a C<$value> is not a number.

=item * Throws C<orientation must be 'vertical' or 'horizontal'> on an
invalid orientation value.

=item * Throws C<sort_bars must be 'value', 'label', or 'none'> on an
invalid sort_bars value.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
        opts => { type => 'hashref', optional => 1 },
	orientation => { type => 'string', memberof => [ 'vertical', 'horizontal' ], optional => 1 },
	sort_bars => { type => 'string', memberof => [ 'value', 'label', 'none' ], optional => 1 }
    }

    Each element of C<$data>: C<[ Str, Num ]> or C<[ Str, Num, HashRef ]>;
    undef C<$value> silently skipped; negative C<$value> becomes positive.

=head4 Output

    HashRef -- { svg_id => 'bar_chart', html => Str }
    html is a Perl character string (UTF-8 flag set, or pure ASCII).

=cut

sub render_bar_chart_snippet {
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of arrays' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};
	my $opts = {%$raw}; delete $opts->{data};

	my $orientation = $opts->{orientation} // 'vertical';
	die "orientation must be 'vertical' or 'horizontal'"
		unless $orientation eq 'vertical' || $orientation eq 'horizontal';

	my $sort_bars = $opts->{sort_bars} // 'none';
	die "sort_bars must be 'value', 'label', or 'none'"
		unless grep { $sort_bars eq $_ } qw(value label none);

	my $max_bars    = int($opts->{max_bars} // 0);
	my $color       = _css_colour($opts->{color}) // 'steelblue';
	my $show_values = $opts->{show_values} ? 1 : 0;
	my $animated    = $opts->{animated}    ? 1 : 0;
	my $value_label = $opts->{value_label} // 'Value';
	my $x_label     = $opts->{x_label}     // '';

	# Normalise data points; negative values become positive (bars show magnitude)
	my @bars;
	for my $pt (@$data) {
		die 'Each data point must be an array reference'
			unless ref($pt) eq 'ARRAY';
		die 'Each data point must have at least 2 elements'
			unless scalar(@$pt) >= 2;
		next unless defined $pt->[1];
		die 'Value must be numeric' unless looks_like_number($pt->[1]);
		push @bars, {
			label => defined($pt->[0]) ? "$pt->[0]" : '',
			value => abs($pt->[1] + 0),
			(scalar(@$pt) >= 3 && ref($pt->[2]) eq 'HASH'
				? (extra => $pt->[2]) : ()),
		};
	}

	# Sort before optional truncation
	if ($sort_bars eq 'value') {
		@bars = sort { $b->{value} <=> $a->{value} } @bars;
	} elsif ($sort_bars eq 'label') {
		@bars = sort { $a->{label} cmp $b->{label} } @bars;
	}

	# Truncate and collapse the tail into an "Other" bar
	if ($max_bars && scalar(@bars) > $max_bars) {
		my @rest  = splice @bars, $max_bars;
		my $other = 0;
		$other += $_->{value} for @rest;
		push @bars, { label => 'Other', value => $other } if @rest;
	}

	# Serialise to JSON for embedding in the <script> block
	my $json_data = _script_json([map {
		my %h = (label => $_->{label}, value => $_->{value} + 0);
		$h{extra} = $_->{extra} if exists $_->{extra};
		\%h;
	} @bars]);

	# Escape strings for safe embedding inside JS double-quoted string literals
	my $js_esc = \&_js_string;
	my $value_label_esc = $js_esc->($value_label);
	my $x_label_esc     = $js_esc->($x_label);

	my $is_categorical = ($color eq 'categorical') ? 1 : 0;
	my $color_esc      = $is_categorical ? 'steelblue' : $js_esc->($color);

	my $svg_id = _chart_id($opts->{id}) // 'bar_chart';
	my $tip_id = $svg_id . '_tip';

	my $width  = $self->{width};
	my $height = $self->{height};
	my $svg_attrs = ($opts->{responsive} // $self->{responsive})
		? qq{viewBox="0 0 $width $height" width="100%"}
		: qq{width="$width" height="$height"};

	# Rotate x-axis labels when there are more than 8 vertical bars
	my $rotate_labels = ($orientation eq 'vertical' && scalar(@bars) > 8) ? 1 : 0;

	# Margins depend on orientation, label rotation, and optional features
	my ($margin_top, $margin_right, $margin_bottom, $margin_left);
	if ($orientation eq 'vertical') {
		$margin_top    = 20;
		$margin_right  = 20;
		$margin_bottom = $rotate_labels
			? ($x_label ? 105 : 85)
			: ($x_label ? 55  : 40);
		$margin_left   = 55;
	} else {
		$margin_top    = 20;
		$margin_right  = $show_values ? 60 : 20;
		$margin_bottom = $x_label ? 55 : 40;
		$margin_left   = 130;
	}
	my $inner_w = $width  - $margin_left - $margin_right;
	my $inner_h = $height - $margin_top  - $margin_bottom;

	# JS colour initialiser and per-bar fill callback
	my $color_init_js = $is_categorical
		? 'var colorOf = d3.scaleOrdinal(' . _default_scheme_js() . ')'
		  . ".domain(data.map(function(d){return d.label;}));"
		: "var colorOf = function() { return \"$color_esc\"; };";
	my $color_func_js = 'function(d) { return colorOf(d.label); }';

	# Rotate x-axis tick labels (vertical orientation only): always with more
	# than 8 bars, and otherwise when a name is wider than its bar (the chart
	# measures them in the browser, as the stacked chart does).
	my $rotate_cond = $rotate_labels ? 'true' : 'rotateX';
	my $rotate_block = $orientation eq 'vertical' ? <<"ROT" : '';
    if ($rotate_cond) g.selectAll(".bc-x-axis text")
        .attr("transform", "rotate(-45)")
        .attr("text-anchor", "end")
        .attr("dx", "-0.6em")
        .attr("dy", "0.15em");
ROT
	my $x_fit_js = $orientation eq 'vertical'
		? _x_label_fit_js($svg_id, 'data.map(function(d){return d.label;})', 0.2, (length($x_label) ? 1 : 0), $height)
		: '';

	# Optional inline value labels rendered on each bar
	my $show_values_block = '';
	if ($show_values) {
		if ($orientation eq 'vertical') {
			$show_values_block = <<"SVB";
    g.selectAll(".bc-val-text").data(data).join("text")
        .attr("class",        "bc-val-text")
        .attr("x",            function(d) { return xScale(d.label) + xScale.bandwidth() / 2; })
        .attr("y",            function(d) { return yScale(d.value) - 4; })
        .attr("text-anchor",  "middle")
        .attr("font-size",    "11px")
        .attr("fill",         "#333")
        .text(function(d) { return d.value.toLocaleString(); });
SVB
		} else {
			$show_values_block = <<"SVB";
    g.selectAll(".bc-val-text").data(data).join("text")
        .attr("class",             "bc-val-text")
        .attr("x",                 function(d) { return xScale(d.value) + 4; })
        .attr("y",                 function(d) { return yScale(d.label) + yScale.bandwidth() / 2; })
        .attr("dominant-baseline", "middle")
        .attr("font-size",         "11px")
        .attr("fill",              "#333")
        .text(function(d) { return d.value.toLocaleString(); });
SVB
		}
	}

	# Optional text label below the bottom axis
	my $x_label_block = '';
	if ($x_label) {
		my $lx = $margin_left + int($inner_w / 2);
		my $ly = $height - 5;
		$x_label_block = <<"XLB";
    svg.append("text")
        .attr("x",           $lx)
        .attr("y",           $ly)
        .attr("text-anchor", "middle")
        .attr("font-size",   "12px")
        .attr("fill",        "#555")
        .text("$x_label_esc");
XLB
	}

	# Optional grow-from-baseline animation on page load
	my $anim_block = '';
	if ($animated) {
		if ($orientation eq 'vertical') {
			$anim_block = <<"ANIM";
    var noAnim = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (!noAnim) {
        var delayPer = data.length > 1 ? Math.min(100, 600 / (data.length - 1)) : 0;
        bars.attr("height", 0).attr("y", innerH)
            .transition().duration(800)
            .delay(function(d, i) { return i * delayPer; })
            .attr("height", function(d) { return Math.max(0, innerH - yScale(d.value)); })
            .attr("y",      function(d) { return yScale(d.value); });
    }
ANIM
		} else {
			$anim_block = <<"ANIM";
    var noAnim = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (!noAnim) {
        var delayPer = data.length > 1 ? Math.min(100, 600 / (data.length - 1)) : 0;
        bars.attr("width", 0)
            .transition().duration(800)
            .delay(function(d, i) { return i * delayPer; })
            .attr("width", function(d) { return Math.max(0, xScale(d.value)); });
    }
ANIM
		}
	}

	# Orientation-specific D3 scale/axis/bar JavaScript
	my $chart_js;
	if ($orientation eq 'vertical') {
		$chart_js = <<"JS";
$x_fit_js    var g = svg.append("g")
        .attr("transform", "translate(" + margin.left + "," + margin.top + ")");

    var xScale = d3.scaleBand()
        .domain(data.map(function(d) { return d.label; }))
        .range([0, innerW])
        .padding(0.2);
    var yMax = d3.max(data, function(d) { return d.value; }) || 0;
    var yScale = d3.scaleLinear()
        .domain([0, yMax]).nice()
        .range([innerH, 0]);

    g.append("g").attr("class", "bc-x-axis")
        .attr("transform", "translate(0," + innerH + ")")
        .call(d3.axisBottom(xScale));
    g.append("g").attr("class", "bc-y-axis")
        .call(d3.axisLeft(yScale));

$rotate_block    var bars = g.selectAll(".bc-bar").data(data).join("rect")
        .attr("class",  "bc-bar")
        .attr("x",      function(d) { return xScale(d.label); })
        .attr("y",      function(d) { return yScale(d.value); })
        .attr("width",  xScale.bandwidth())
        .attr("height", function(d) { return Math.max(0, innerH - yScale(d.value)); })
        .attr("fill",   $color_func_js)
        .attr("rx", 2)
        .on("mouseover", function(event, d) {
            var tc = "<strong>" + esc(d.label) + "<\\/strong><br>" + esc(valLabel) + ": " + d.value.toLocaleString();
            if (d.extra) {
                Object.entries(d.extra).forEach(function(kv) {
                    tc += "<br>" + esc(kv[0]) + ": " + esc(String(kv[1]));
                });
            }
            tip.html(tc)
               .style("display", "block")
               .style("left", (event.pageX + 12) + "px")
               .style("top",  (event.pageY - 24) + "px");
        })
        .on("mousemove", function(event) {
            tip.style("left", (event.pageX + 12) + "px")
               .style("top",  (event.pageY - 24) + "px");
        })
        .on("mouseout", function() { tip.style("display", "none"); });

$anim_block$show_values_block$x_label_block
JS
	} else {
		$chart_js = <<"JS";
    var g = svg.append("g")
        .attr("transform", "translate(" + margin.left + "," + margin.top + ")");

    var yScale = d3.scaleBand()
        .domain(data.map(function(d) { return d.label; }))
        .range([0, innerH])
        .padding(0.2);
    var xMax = d3.max(data, function(d) { return d.value; }) || 0;
    var xScale = d3.scaleLinear()
        .domain([0, xMax]).nice()
        .range([0, innerW]);

    g.append("g").attr("class", "bc-x-axis")
        .attr("transform", "translate(0," + innerH + ")")
        .call(d3.axisBottom(xScale));
    g.append("g").attr("class", "bc-y-axis")
        .call(d3.axisLeft(yScale));

    var bars = g.selectAll(".bc-bar").data(data).join("rect")
        .attr("class",  "bc-bar")
        .attr("x",      0)
        .attr("y",      function(d) { return yScale(d.label); })
        .attr("width",  function(d) { return Math.max(0, xScale(d.value)); })
        .attr("height", yScale.bandwidth())
        .attr("fill",   $color_func_js)
        .attr("rx", 2)
        .on("mouseover", function(event, d) {
            var tc = "<strong>" + esc(d.label) + "<\\/strong><br>" + esc(valLabel) + ": " + d.value.toLocaleString();
            if (d.extra) {
                Object.entries(d.extra).forEach(function(kv) {
                    tc += "<br>" + esc(kv[0]) + ": " + esc(String(kv[1]));
                });
            }
            tip.html(tc)
               .style("display", "block")
               .style("left", (event.pageX + 12) + "px")
               .style("top",  (event.pageY - 24) + "px");
        })
        .on("mousemove", function(event) {
            tip.style("left", (event.pageX + 12) + "px")
               .style("top",  (event.pageY - 24) + "px");
        })
        .on("mouseout", function() { tip.style("display", "none"); });

$anim_block$show_values_block$x_label_block
JS
	}

	my $html = <<"HTML";
<style>
    #$svg_id { display: block; }
    #$tip_id {
	position: absolute;
	background: rgba(255,255,255,0.95);
	border: 1px solid #ccc;
	border-radius: 4px;
	padding: 6px 10px;
	font-size: 12px;
	pointer-events: none;
	display: none;
	line-height: 1.6;
    }
    .bc-bar { cursor: default; }
    .bc-bar:hover { opacity: 0.8; }
    .bc-val-text { pointer-events: none; }
</style>
<svg id="$svg_id" $svg_attrs></svg>
<div id="$tip_id"></div>
<script@{[ $self->_nonce_attr ]}>
(function() {
    var data     = $json_data;
    var innerW   = $inner_w;
    var innerH   = $inner_h;
    var valLabel = "$value_label_esc";
    var margin   = { top: $margin_top, right: $margin_right, bottom: $margin_bottom, left: $margin_left };
    $color_init_js

    function esc(s) {
        return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    }

    var svg = d3.select("#$svg_id");
    var tip = d3.select("#$tip_id");

$chart_js})();
</script>
HTML

	return { svg_id => $svg_id, html => $html };
}

=head2 render_line_chart_with_tooltips

    $html = $chart->render_line_chart_with_tooltips($data);

Generates HTML and JavaScript code to render a line chart with mouseover tooltips.
Accepts the following arguments:

=over 4

=item * C<$data> - An array reference containing data points. Each data point should
be an array reference with two elements: the label (string) and the value (numeric).

=back

Returns a string containing the HTML and JavaScript code for the chart.
The JavaScript tooltip strings use C<< <\/b> >> (with a backslash) rather than
C<< </b> >> to satisfy html-tidy's requirement that C<< </ >> followed by a
letter not appear literally inside C<< <script> >> blocks.

=head3 Errors

=over 4

=item * Throws C<Data must be an array of arrays> when C<$data> is not an ARRAY reference.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
    }

    Each element of C<$data> is C<[ Str, Num ]>; passing C<undef> or a
    non-arrayref dies.

=head4 Output

    Str -- complete HTML5 document; mouseover tooltip reveals label and value.
           Tooltip strings use C<< <\/b> >> not C<< </b> >>.

=cut

sub render_line_chart_with_tooltips
{
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of arrays' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};

	# Generate JSON for data
	my $json_data = _script_json([
		map { { label => $_->[0], value => $_->[1] } } @$data
	]);

	# Generate HTML and D3.js code
	my $html = $self->_preamble();
	$html .= <<"HTML";
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>@{[ $self->_title_html() ]}</title>
    <script@{[ $self->_nonce_attr ]} src="https://d3js.org/d3.v7.min.js"></script>
    <style>
	.tooltip {
	    position: absolute;
	    background-color: white;
	    border: 1px solid #ccc;
	    padding: 5px;
	    font-size: 12px;
	    pointer-events: none;
	    opacity: 0;
	    transition: opacity 0.2s ease-in-out;
	}
    </style>
</head>
<body>
    <h1 style="text-align: center;">@{[ $self->_title_html() ]}</h1>
    <svg id="chart" ${\ $self->_svg_attrs() }></svg>
    <div class="tooltip" id="tooltip"></div>
    <script@{[ $self->_nonce_attr ]}>
	const data = $json_data;
	$ESC_JS

	const svg = d3.select("#chart");
	const tooltip = d3.select("#tooltip");
	const margin = { top: 20, right: 30, bottom: 40, left: 40 };
	const width = $self->{width} - margin.left - margin.right;
	const height = $self->{height} - margin.top - margin.bottom;

	const x = d3.scalePoint()
	    .domain(data.map(d => d.label))
	    .range([0, width]);

	const y = d3.scaleLinear()
	    .domain([0, d3.max(data, d => d.value)])
	    .nice()
	    .range([height, 0]);

	const chart = svg.append("g")
	    .attr("transform", `translate(\${margin.left},\${margin.top})`);

	// Draw line
	const line = d3.line()
	    .x(d => x(d.label))
	    .y(d => y(d.value));

	chart.append("path")
	    .datum(data)
	    .attr("fill", "none")
	    .attr("stroke", "steelblue")
	    .attr("stroke-width", 2)
	    .attr("d", line);

	// Add points to the line
	chart.selectAll("circle")
	    .data(data)
	    .join("circle")
	    .attr("cx", d => x(d.label))
	    .attr("cy", d => y(d.value))
	    .attr("r", 4)
	    .attr("fill", "steelblue")
	    .on("mouseover", (event, d) => {
		tooltip.style("opacity", 1)
		       .html(`Label: <b>\${esc(d.label)}<\\/b><br>Value: <b>\${esc(d.value)}<\\/b>`)
		       .style("left", (event.pageX + 10) + "px")
		       .style("top", (event.pageY - 30) + "px");
	    })
	    .on("mousemove", (event) => {
		tooltip.style("left", (event.pageX + 10) + "px")
		       .style("top", (event.pageY - 30) + "px");
	    })
	    .on("mouseout", () => {
		tooltip.style("opacity", 0);
	    });

	// Add axes
	chart.append("g")
	    .call(d3.axisLeft(y));

	chart.append("g")
	    .attr("transform", `translate(0,\${height})`)
	    .call(d3.axisBottom(x))
	    .selectAll("text")
	    .attr("transform", "rotate(-45)")
	    .style("text-anchor", "end");
    </script>
</body>
</html>
HTML

    return $html;
}

=head2 render_line_chart_snippet

    my $fragment = $chart->render_line_chart_snippet($data);
    my $fragment = $chart->render_line_chart_snippet($data, \%opts);
    # $fragment->{svg_id} - the id attribute of the <svg> element
    # $fragment->{html}   - embeddable HTML fragment (style + svg + script)

Generates an embeddable HTML fragment for a line chart with mouseover tooltips.
Unlike C<render_line_chart_with_tooltips>, this method returns a fragment with
no C<<!DOCTYPE>>, C<<html>>, C<<head>>, or C<<body>> wrapper, suitable for
splicing directly into a Mojolicious TT (or any other) layout.

The caller is responsible for loading D3 in the page C<<head>>, e.g.:

    <script@{[ $self->_nonce_attr ]} src="https://d3js.org/d3.v7.min.js"></script>

=head3 Arguments

=over 4

=item * C<$data> - An array reference of data points. Each point is an array
reference with two required elements - the label (string) and the value
(numeric) - and an optional third element: a hash reference of extra key/value
pairs to display in the tooltip after the label and value rows.

    [$x, $y]          # basic point
    [$x, $y, \%row]   # point with extra tooltip data

=item * C<\%opts> - Optional hash reference of rendering options:

=over 4

=item * C<id> (string, default C<'chart'>) - Override the C<id> attribute of
the C<<svg>> element.  Use this when embedding multiple charts on the same page.

=item * C<responsive> (boolean, default C<0>) - If true, emit
C<viewBox="0 0 W H" width="100%">, with no C<height>, instead of fixed pixel
dimensions, so the chart scales with its container.  Falls back to
C<< $self->{responsive} >> when not set per call.

=back

=back

=head3 Return value

A hash reference with:

=over 4

=item * C<svg_id> - The C<id> attribute used on the C<<svg>> element.

=item * C<html> - The embeddable fragment string (Perl character string).

=back

=head3 Errors

=over 4

=item * Dies with C<'Data must be an array of arrays'> when C<$data> is not an
ARRAY reference.

=back

=head3 Side effects

None.  The method is read-only.

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
        opts => {
            type     => 'hashref',
            optional => 1,
            keys     => {
                id         => { type => 'string',  optional => 1 },
                responsive => { type => 'boolean', optional => 1 },
            },
        },
    }

    Each element of C<$data> is C<[ Str, Num ]>, or C<[ Str, Num, HashRef ]>.

=head4 Output

    { type => 'hashref' }   # svg_id and html, both strings

=cut

sub render_line_chart_snippet
{
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of arrays' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};
	my $opts = {%$raw}; delete $opts->{data};

	my $json_data = _script_json([
		map {
			my $point = { label => $_->[0], value => $_->[1] };
			$point->{extra} = $_->[2] if ref($_->[2]) eq 'HASH';
			$point
		} @$data
	]);

	my $svg_id  = _chart_id($opts->{id}) // 'chart';
	my $tip_id  = $svg_id . '_tooltip';
	my $w = $self->{width};
	my $h = $self->{height};
	my $svg_attrs = ($opts->{responsive} // $self->{responsive})
		? qq{viewBox="0 0 $w $h" width="100%"}
		: qq{width="$w" height="$h" style="border: 1px solid black;"};

	my $html = <<"HTML";
<style>
    .tooltip {
	position: absolute;
	background-color: white;
	border: 1px solid #ccc;
	padding: 5px;
	font-size: 12px;
	pointer-events: none;
	opacity: 0;
	transition: opacity 0.2s ease-in-out;
    }
</style>
<svg id="$svg_id" $svg_attrs></svg>
<div class="tooltip" id="$tip_id"></div>
<script@{[ $self->_nonce_attr ]}>
    const data = $json_data;
    $ESC_JS

    const svg = d3.select("#$svg_id");
    const tooltip = d3.select("#$tip_id");
    const margin = { top: 20, right: 30, bottom: 40, left: 40 };
    const width = $w - margin.left - margin.right;
    const height = $h - margin.top - margin.bottom;

    const x = d3.scalePoint()
	.domain(data.map(d => d.label))
	.range([0, width]);

    const y = d3.scaleLinear()
	.domain([0, d3.max(data, d => d.value)])
	.nice()
	.range([height, 0]);

    const chart = svg.append("g")
	.attr("transform", `translate(\${margin.left},\${margin.top})`);

    const line = d3.line()
	.x(d => x(d.label))
	.y(d => y(d.value));

    chart.append("path")
	.datum(data)
	.attr("fill", "none")
	.attr("stroke", "steelblue")
	.attr("stroke-width", 2)
	.attr("d", line);

    chart.selectAll("circle")
	.data(data)
	.join("circle")
	.attr("cx", d => x(d.label))
	.attr("cy", d => y(d.value))
	.attr("r", 4)
	.attr("fill", "steelblue")
	.on("mouseover", (event, d) => {
	    let ttHtml = `Label: <b>\${esc(d.label)}<\\/b><br>Value: <b>\${esc(d.value)}<\\/b>`;
	    if (d.extra) {
		Object.entries(d.extra).forEach(([k, v]) => {
		    ttHtml += `<br>\${esc(k)}: <b>\${esc(v)}<\\/b>`;
		});
	    }
	    tooltip.style("opacity", 1)
		   .html(ttHtml)
		   .style("left", (event.pageX + 10) + "px")
		   .style("top", (event.pageY - 30) + "px");
	})
	.on("mousemove", (event) => {
	    tooltip.style("left", (event.pageX + 10) + "px")
		   .style("top", (event.pageY - 30) + "px");
	})
	.on("mouseout", () => {
	    tooltip.style("opacity", 0);
	});

    chart.append("g")
	.call(d3.axisLeft(y));

    chart.append("g")
	.attr("transform", `translate(0,\${height})`)
	.call(d3.axisBottom(x))
	.selectAll("text")
	.attr("transform", "rotate(-45)")
	.style("text-anchor", "end");
</script>
HTML

	return { svg_id => $svg_id, html => $html };
}

=head2 render_zoomable_line_chart_snippet

    my $fragment = $chart->render_zoomable_line_chart_snippet($data);
    my $fragment = $chart->render_zoomable_line_chart_snippet($data, { animated => 1 });
    # $fragment->{svg_id} - the id attribute of the <svg> element
    # $fragment->{html}   - embeddable HTML fragment (style + button + svg + script)

Like C<render_line_chart_snippet>, but adds brush-to-zoom: the user can drag
across a range of the x-axis to zoom into that region. A I<Reset zoom> button
(hidden until a zoom is active) returns the chart to its original extent.
Subsequent brushes on the zoomed view zoom in further; Reset always returns to
the full dataset.

The caller is responsible for loading D3 in the page C<<head>>.

Accepts the same arguments as C<render_line_chart_snippet>: an array reference
of data points, each C<[$x, $y]> or C<[$x, $y, \%extra]>, plus an optional
second argument C<$opts> (hashref).

=head3 Options

=over 4

=item * C<animated> (boolean, default C<0>) - when true, the initial page load
animates the line drawing left-to-right via the C<stroke-dashoffset> technique
(1200 ms, C<d3.easeLinear>), then fades in data-point circles after the line
finishes (300 ms after a 1200 ms delay).  Respects
C<prefers-reduced-motion>: when the user has requested reduced motion the line
is drawn immediately at full opacity.  Subsequent zoom and reset redraws are
never animated regardless of this flag.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
        opts => { type => 'hashref', optional => 1, default => {} },
    }

    Each element of C<$data> is C<[ Str, Num ]> or C<[ Str, Num, HashRef ]>;
    passing C<undef> or a non-arrayref dies.
    Recognised C<opts> key: C<animated> (boolean, default C<0>).

=head4 Output

    HashRef -- C<{ svg_id =E<gt> 'chart', html =E<gt> Str }>;
               embeddable fragment; no DOCTYPE, no page shell, no D3 CDN tag.

=head3 Errors

Dies with I<Data must be an array of arrays> if C<$data> is not an arrayref.

=cut

sub render_zoomable_line_chart_snippet
{
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of arrays' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};
	my $opts = {%$raw}; delete $opts->{data};

	my $json_data = _script_json([
		map {
			my $point = { label => $_->[0], value => $_->[1] };
			$point->{extra} = $_->[2] if ref($_->[2]) eq 'HASH';
			$point
		} @$data
	]);

	my $svg_id = _chart_id($opts->{id}) // 'chart';
	my $tip_id = $svg_id . '_tooltip';
	my $rst_id = $svg_id . '_reset';
	my $w      = $self->{width};
	my $h      = $self->{height};
	my $svg_attrs = ($opts->{responsive} // $self->{responsive})
		? qq{viewBox="0 0 $w $h" width="100%"}
		: qq{width="$w" height="$h" style="border: 1px solid black;"};

	# Single-quote heredoc so <\/b> is preserved verbatim in the output —
	# double-quote would require <\\/b> to survive Perl interpolation.
	my $circle_handlers = <<'HANDLERS';
		.on("mouseover", (event, d) => {
		    let ttHtml = `Label: <b>${esc(d.label)}<\/b><br>Value: <b>${esc(d.value)}<\/b>`;
		    if (d.extra) {
			Object.entries(d.extra).forEach(([k, v]) => {
			    ttHtml += `<br>${esc(k)}: <b>${esc(v)}<\/b>`;
			});
		    }
		    tooltip.style("opacity", 1)
			   .html(ttHtml)
			   .style("left", (event.pageX + 10) + "px")
			   .style("top",  (event.pageY - 30) + "px");
		})
		.on("mousemove", (event) => {
		    tooltip.style("left", (event.pageX + 10) + "px")
			   .style("top",  (event.pageY - 30) + "px");
		})
		.on("mouseout", () => {
		    tooltip.style("opacity", 0);
		})
HANDLERS

	my $init_flag   = $opts->{animated} ? 'let initialDrawDone = false;' : '';

	my $redraw_body;
	if ($opts->{animated}) {
		$redraw_body = <<"ANIM";
	if (!initialDrawDone) {
	    var prefersReduced = window.matchMedia &&
		window.matchMedia('(prefers-reduced-motion: reduce)').matches;
	    linePath.datum(newData).attr("d", lineFn);
	    if (prefersReduced) {
		linePath.attr("stroke-dasharray", null).attr("stroke-dashoffset", null);
	    } else {
		const L = linePath.node().getTotalLength();
		linePath
		    .attr("stroke-dasharray", L)
		    .attr("stroke-dashoffset", L)
		    .transition()
		    .duration(1200)
		    .ease(d3.easeLinear)
		    .attr("stroke-dashoffset", 0);
	    }
	    chart.selectAll("circle.pt")
		.data(newData, d => d.label)
		.join(
		    enter => enter.append("circle")
			.attr("class", "pt")
			.attr("r", 4)
			.attr("fill", "steelblue")
			.attr("cx", d => x(d.label))
			.attr("cy", d => y(d.value))
			.attr("opacity", prefersReduced ? 1 : 0)
		)
$circle_handlers		.transition()
		.duration(prefersReduced ? 0 : 300)
		.delay(prefersReduced ? 0 : 1200)
		.attr("opacity", 1);
	    initialDrawDone = true;
	} else {
	    linePath.datum(newData).transition(t).attr("d", lineFn);
	    chart.selectAll("circle.pt")
		.data(newData, d => d.label)
		.join(
		    enter => enter.append("circle")
			.attr("class", "pt")
			.attr("r", 4)
			.attr("fill", "steelblue")
			.attr("cx", d => x(d.label))
			.attr("cy", d => y(d.value))
		)
$circle_handlers		.transition(t)
		.attr("cx", d => x(d.label))
		.attr("cy", d => y(d.value));
	}
ANIM
	} else {
		$redraw_body = <<"PLAIN";
	linePath.datum(newData).transition(t).attr("d", lineFn);

	chart.selectAll("circle.pt")
	    .data(newData, d => d.label)
	    .join(
		enter => enter.append("circle")
		    .attr("class", "pt")
		    .attr("r", 4)
		    .attr("fill", "steelblue")
		    .attr("cx", d => x(d.label))
		    .attr("cy", d => y(d.value))
	    )
$circle_handlers	    .transition(t)
	    .attr("cx", d => x(d.label))
	    .attr("cy", d => y(d.value));
PLAIN
	}

	my $html = <<"HTML";
<style>
    .tooltip {
	position: absolute;
	background-color: white;
	border: 1px solid #ccc;
	padding: 5px;
	font-size: 12px;
	pointer-events: none;
	opacity: 0;
	transition: opacity 0.2s ease-in-out;
    }
    #$rst_id {
	display: none;
	margin-bottom: 4px;
	cursor: pointer;
    }
    .brush .selection {
	fill: steelblue;
	fill-opacity: 0.15;
	stroke: steelblue;
	stroke-width: 1;
    }
</style>
<button id="$rst_id">Reset zoom</button>
<svg id="$svg_id" $svg_attrs></svg>
<div class="tooltip" id="$tip_id"></div>
<script@{[ $self->_nonce_attr ]}>
    const allData     = $json_data;
    $ESC_JS
    let   currentData = allData.slice();

    const svg      = d3.select("#$svg_id");
    const tooltip  = d3.select("#$tip_id");
    const resetBtn = d3.select("#$rst_id");
    const margin   = { top: 20, right: 30, bottom: 40, left: 40 };
    const width    = $w  - margin.left - margin.right;
    const height   = $h - margin.top  - margin.bottom;

    const chart = svg.append("g")
	.attr("transform", `translate(\${margin.left},\${margin.top})`);

    // Scales (domain set in redraw)
    const x = d3.scalePoint().range([0, width]);
    const y = d3.scaleLinear().range([height, 0]);

    const lineFn = d3.line()
	.x(d => x(d.label))
	.y(d => y(d.value));

    // Brush appended first so circles sit above it and receive mouse events
    const brush = d3.brushX()
	.extent([[0, 0], [width, height]])
	.on("end", brushed);
    const brushGroup = chart.append("g").attr("class", "brush").call(brush);

    const linePath = chart.append("path")
	.attr("fill", "none")
	.attr("stroke", "steelblue")
	.attr("stroke-width", 2);

    const yAxisG = chart.append("g");
    const xAxisG = chart.append("g").attr("transform", `translate(0,\${height})`);

    $init_flag

    function redraw(newData, ms) {
	x.domain(newData.map(d => d.label));
	y.domain([Math.min(0, d3.min(newData, d => d.value)), d3.max(newData, d => d.value)]).nice();

	const t = svg.transition().duration(ms);

	xAxisG.transition(t)
	    .call(d3.axisBottom(x))
	    .selectAll("text")
	    .attr("transform", "rotate(-45)")
	    .style("text-anchor", "end");

	yAxisG.transition(t).call(d3.axisLeft(y));

$redraw_body    }

    redraw(currentData, 0);

    function brushed(event) {
	if (!event.selection) return;
	const [x0, x1] = event.selection;
	const zoomed = currentData.filter(d => {
	    const px = x(d.label);
	    return px >= x0 - 1 && px <= x1 + 1;
	});
	brushGroup.call(brush.move, null);   // clear brush rectangle
	if (zoomed.length < 2) return;
	currentData = zoomed;
	redraw(currentData, 500);
	resetBtn.style("display", "inline-block");
    }

    resetBtn.on("click", () => {
	currentData = allData.slice();
	redraw(currentData, 500);
	resetBtn.style("display", "none");
    });
</script>
HTML

	return { svg_id => $svg_id, html => $html };
}

=head2 render_multi_series_line_chart_with_tooltips

    $html = $chart->render_multi_series_line_chart_with_tooltips($data);

Generates HTML and JavaScript code to render a chart of many lines with mouseover tooltips.

Accepts the following arguments:

=over 4

=item * C<$data> - An array reference of series hashes. Each element is a hashref
with a C<name> key (string) and a C<data> key (array reference of C<< {label, value} >>
hashrefs).

    [
        { name => 'Series A', data => [{ label => 'Jan', value => 100 }, ...] },
        ...
    ]

=back

Returns a string containing the HTML and JavaScript code for the chart.
Tooltip strings use C<< <\/b> >> rather than C<< </b> >> for html-tidy compliance.

=head3 Errors

=over 4

=item * Throws C<Data must be an array of hashes> when C<$data> is not an ARRAY reference.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
    }

    Each element of C<$data> is a hashref with keys C<name> (string) and
    C<data> (arrayref of hashrefs with C<label> and C<value> keys);
    passing C<undef> or a non-arrayref dies.

=head4 Output

    Str -- complete HTML5 document; one coloured line per series with mouseover tooltips.

=cut

sub render_multi_series_line_chart_with_tooltips
{
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of hashes' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of hashes' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};

	my $json_data = _script_json($data);

	# Generate HTML and D3.js code
	my $html = $self->_preamble();
	$html .= <<"HTML";
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>@{[ $self->_title_html() ]}</title>
    <script@{[ $self->_nonce_attr ]} src="https://d3js.org/d3.v7.min.js"></script>
    <style>
	.tooltip {
	    position: absolute;
	    background-color: white;
	    border: 1px solid #ccc;
	    padding: 5px;
	    font-size: 12px;
	    pointer-events: none;
	    opacity: 0;
	    transition: opacity 0.2s ease-in-out;
	}
    </style>
</head>
<body>
    <h1 style="text-align: center;">@{[ $self->_title_html() ]}</h1>
    <svg id="chart" ${\ $self->_svg_attrs() }></svg>
    <div class="tooltip" id="tooltip"></div>
    <script@{[ $self->_nonce_attr ]}>
	const data = $json_data;
	$ESC_JS

	const svg = d3.select("#chart");
	const tooltip = d3.select("#tooltip");
	const margin = { top: 20, right: 30, bottom: 40, left: 40 };
	const width = $self->{width} - margin.left - margin.right;
	const height = $self->{height} - margin.top - margin.bottom;

	const chart = svg.append("g")
	    .attr("transform", `translate(\${margin.left},\${margin.top})`);

	// Extract all labels and flatten them into a unique array
	const allLabels = Array.from(new Set(data.flatMap(series => series.data.map(d => d.label))));

	const x = d3.scalePoint()
	    .domain(allLabels)
	    .range([0, width]);

	const y = d3.scaleLinear()
	    .domain([0, d3.max(data.flatMap(series => series.data.map(d => d.value)))])
	    .nice()
	    .range([height, 0]);

	// Define color scale for series
	const color = d3.scaleOrdinal($CATEGORY10_JS);

	// Add axes
	chart.append("g")
	    .call(d3.axisLeft(y));

	chart.append("g")
	    .attr("transform", `translate(0,\${height})`)
	    .call(d3.axisBottom(x))
	    .selectAll("text")
	    .attr("transform", "rotate(-45)")
	    .style("text-anchor", "end");

	// Draw lines for each series
	data.forEach((series, i) => {
	    const line = d3.line()
		.x(d => x(d.label))
		.y(d => y(d.value));

	    // Add line
	    chart.append("path")
		.datum(series.data)
		.attr("fill", "none")
		.attr("stroke", color(i))
		.attr("stroke-width", 2)
		.attr("d", line);

	    // Add points and tooltips
	    chart.selectAll(\`circle.series-\${i}\`)
		.data(series.data)
		.join("circle")
		.attr("class", \`series-\${i}\`)
		.attr("cx", d => x(d.label))
		.attr("cy", d => y(d.value))
		.attr("r", 4)
		.attr("fill", color(i))
		.on("mouseover", (event, d) => {
		    tooltip.style("opacity", 1)
			   .html(\`Series: <b>\${esc(series.name)}<\\/b><br>Label: <b>\${esc(d.label)}<\\/b><br>Value: <b>\${esc(d.value)}<\\/b>\`)
			   .style("left", (event.pageX + 10) + "px")
			   .style("top", (event.pageY - 30) + "px");
		})
		.on("mousemove", (event) => {
		    tooltip.style("left", (event.pageX + 10) + "px")
			   .style("top", (event.pageY - 30) + "px");
		})
		.on("mouseout", () => {
		    tooltip.style("opacity", 0);
		});
	});
    </script>
</body>
</html>
HTML

    return $html;
}

=head2 render_multi_series_line_chart_with_animated_tooltips

    $html = $chart->render_multi_series_line_chart_with_animated_tooltips($data);

Generates HTML and JavaScript code to render a chart of many lines with animated mouseover tooltips.

Accepts the following arguments:

=over 4

=item * C<$data> - Same format as C<render_multi_series_line_chart_with_tooltips>:
an array reference of C<< { name, data } >> series hashes.

=back

Returns a string containing the complete HTML5 document.
The tooltip appears with a CSS C<translateY> slide-in animation.
Tooltip strings use C<< <\/b> >> for html-tidy compliance.

=head3 Errors

=over 4

=item * Throws C<Data must be an array of hashes> when C<$data> is not an ARRAY reference.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
    }

    Each element of C<$data> is a hashref with keys C<name> (string) and
    C<data> (arrayref of hashrefs with C<label> and C<value> keys);
    passing C<undef> or a non-arrayref dies.

=head4 Output

    Str -- complete HTML5 document; animated tooltip uses CSS translateY transition.

=cut

sub render_multi_series_line_chart_with_animated_tooltips
{
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of hashes' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of hashes' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};

	# Generate JSON for data
	my $json_data = _script_json($data);

	# Generate HTML and D3.js code
	my $html = $self->_preamble();
	$html .= <<"HTML";
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>@{[ $self->_title_html() ]}</title>
    <script@{[ $self->_nonce_attr ]} src="https://d3js.org/d3.v7.min.js"></script>
    <style>
	.tooltip {
	    position: absolute;
	    background-color: white;
	    border: 1px solid #ccc;
	    padding: 5px;
	    font-size: 12px;
	    pointer-events: none;
	    opacity: 0;
	    transform: translateY(-10px);
	    transition: opacity 0.2s ease-in-out, transform 0.2s ease-in-out;
	}
    </style>
</head>
<body>
    <h1 style="text-align: center;">@{[ $self->_title_html() ]}</h1>
    <svg id="chart" ${\ $self->_svg_attrs() }></svg>
    <div class="tooltip" id="tooltip"></div>
    <script@{[ $self->_nonce_attr ]}>
	const data = $json_data;
	$ESC_JS

	const svg = d3.select("#chart");
	const tooltip = d3.select("#tooltip");
	const margin = { top: 20, right: 30, bottom: 40, left: 40 };
	const width = $self->{width} - margin.left - margin.right;
	const height = $self->{height} - margin.top - margin.bottom;

	const chart = svg.append("g")
	    .attr("transform", `translate(\${margin.left},\${margin.top})`);

	// Extract all labels and flatten them into a unique array
	const allLabels = Array.from(new Set(data.flatMap(series => series.data.map(d => d.label))));

	const x = d3.scalePoint()
	    .domain(allLabels)
	    .range([0, width]);

	const y = d3.scaleLinear()
	    .domain([0, d3.max(data.flatMap(series => series.data.map(d => d.value)))])
	    .nice()
	    .range([height, 0]);

	// Define color scale for series
	const color = d3.scaleOrdinal($CATEGORY10_JS);

	// Add axes
	chart.append("g")
	    .call(d3.axisLeft(y));

	chart.append("g")
	    .attr("transform", `translate(0,\${height})`)
	    .call(d3.axisBottom(x))
	    .selectAll("text")
	    .attr("transform", "rotate(-45)")
	    .style("text-anchor", "end");

	// Draw lines for each series
	data.forEach((series, i) => {
	    const line = d3.line()
		.x(d => x(d.label))
		.y(d => y(d.value));

	    // Add line
	    chart.append("path")
		.datum(series.data)
		.attr("fill", "none")
		.attr("stroke", color(i))
		.attr("stroke-width", 2)
		.attr("d", line);

	    // Add points and tooltips
	    chart.selectAll(\`circle.series-\${i}\`)
		.data(series.data)
		.join("circle")
		.attr("class", \`series-\${i}\`)
		.attr("cx", d => x(d.label))
		.attr("cy", d => y(d.value))
		.attr("r", 4)
		.attr("fill", color(i))
		.on("mouseover", (event, d) => {
		    tooltip.style("opacity", 1)
			   .style("transform", "translateY(0)")
			   .html(\`Series: <b>\${esc(series.name)}<\\/b><br>Label: <b>\${esc(d.label)}<\\/b><br>Value: <b>\${esc(d.value)}<\\/b>\`)
			   .style("left", (event.pageX + 10) + "px")
			   .style("top", (event.pageY - 30) + "px");
		})
		.on("mousemove", (event) => {
		    tooltip.style("left", (event.pageX + 10) + "px")
			   .style("top", (event.pageY - 30) + "px");
		})
		.on("mouseout", () => {
		    tooltip.style("opacity", 0)
			   .style("transform", "translateY(-10px)");
		});
	});
    </script>
</body>
</html>
HTML

    return $html;
}

=head2 render_multi_series_line_chart_with_legends

    $html = $chart->render_multi_series_line_chart_with_legends($data);

Generates HTML and JavaScript code to render a chart of many lines with a static
colour legend. Each series gets a labelled colour swatch in the legend area.

Accepts the following arguments:

=over 4

=item * C<$data> - Same format as C<render_multi_series_line_chart_with_tooltips>:
an array reference of C<< { name, data } >> series hashes.

=back

Returns a string containing the complete HTML5 document. The stylesheet defines
a C<.legend> CSS class used by the D3-generated legend elements.

=head3 Errors

=over 4

=item * Throws C<Data must be an array of hashes> when C<$data> is not an ARRAY reference.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
    }

    Each element of C<$data> is a hashref with keys C<name> (string) and
    C<data> (arrayref of hashrefs with C<label> and C<value> keys);
    passing C<undef> or a non-arrayref dies.

=head4 Output

    Str -- complete HTML5 document; static colour legend rendered as SVG C<g> elements
           with the C<.legend> CSS class applied via D3 C<.attr("class", "legend")>.

=cut

sub render_multi_series_line_chart_with_legends {
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of hashes' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of hashes' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};

	# Generate JSON for data
	my $json_data = _script_json($data);

	# Generate HTML and D3.js code
	my $html = $self->_preamble();
	$html .= <<"HTML";
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>@{[ $self->_title_html() ]}</title>
    <script@{[ $self->_nonce_attr ]} src="https://d3js.org/d3.v7.min.js"></script>
    <style>
        .tooltip {
            position: absolute;
            background-color: white;
            border: 1px solid #ccc;
            padding: 5px;
            font-size: 12px;
            pointer-events: none;
            opacity: 0;
            transform: translateY(-10px);
            transition: opacity 0.2s ease-in-out, transform 0.2s ease-in-out;
        }
        .legend {
            font-size: 12px;
            cursor: pointer;
        }
        .legend rect {
            stroke-width: 1;
            stroke: #ccc;
        }
    </style>
</head>
<body>
    <h1 style="text-align: center;">@{[ $self->_title_html() ]}</h1>
    <svg id="chart" ${\ $self->_svg_attrs() }></svg>
    <div class="tooltip" id="tooltip"></div>
    <script@{[ $self->_nonce_attr ]}>
        const data = $json_data;
        $ESC_JS

        const svg = d3.select("#chart");
        const tooltip = d3.select("#tooltip");
        const margin = { top: 20, right: 120, bottom: 40, left: 40 };
        const width = $self->{width} - margin.left - margin.right;
        const height = $self->{height} - margin.top - margin.bottom;

        const chart = svg.append("g")
            .attr("transform", `translate(\${margin.left},\${margin.top})`);

        const legendArea = svg.append("g")
            .attr("transform", `translate(\${width + margin.left + 20},\${margin.top})`);

	// Extract all labels and flatten them into a unique array
        const allLabels = Array.from(new Set(data.flatMap(series => series.data.map(d => d.label))));

        const x = d3.scalePoint()
            .domain(allLabels)
            .range([0, width]);

        const y = d3.scaleLinear()
            .domain([0, d3.max(data.flatMap(series => series.data.map(d => d.value)))])
            .nice()
            .range([height, 0]);

	// Define color scale for series
        const color = d3.scaleOrdinal($CATEGORY10_JS);

        // Add axes
        chart.append("g")
            .call(d3.axisLeft(y));

        chart.append("g")
            .attr("transform", `translate(0,\${height})`)
            .call(d3.axisBottom(x))
            .selectAll("text")
            .attr("transform", "rotate(-45)")
            .style("text-anchor", "end");

        // Draw lines for each series
        data.forEach((series, i) => {
            const line = d3.line()
                .x(d => x(d.label))
                .y(d => y(d.value));

            // Add line
            chart.append("path")
                .datum(series.data)
                .attr("fill", "none")
                .attr("stroke", color(i))
                .attr("stroke-width", 2)
                .attr("class", \`line-\${i}\`)
                .attr("d", line);

            // Add points and tooltips
            chart.selectAll(\`circle.series-\${i}\`)
                .data(series.data)
                .join("circle")
                .attr("class", \`series-\${i}\`)
                .attr("cx", d => x(d.label))
                .attr("cy", d => y(d.value))
                .attr("r", 4)
                .attr("fill", color(i))
                .on("mouseover", (event, d) => {
                    tooltip.style("opacity", 1)
                           .style("transform", "translateY(0)")
                           .html(\`Series: <b>\${esc(series.name)}<\\/b><br>Label: <b>\${esc(d.label)}<\\/b><br>Value: <b>\${esc(d.value)}<\\/b>\`)
                           .style("left", (event.pageX + 10) + "px")
                           .style("top", (event.pageY - 30) + "px");
                })
                .on("mousemove", (event) => {
                    tooltip.style("left", (event.pageX + 10) + "px")
                           .style("top", (event.pageY - 30) + "px");
                })
                .on("mouseout", () => {
                    tooltip.style("opacity", 0)
                           .style("transform", "translateY(-10px)");
                });
        });

        // Add legend
        data.forEach((series, i) => {
            const legend = legendArea.append("g")
                .attr("transform", `translate(0, \${i * 20})`)
                .attr("class", "legend");

            legend.append("rect")
                .attr("width", 12)
                .attr("height", 12)
                .attr("fill", color(i));

            legend.append("text")
                .attr("x", 20)
                .attr("y", 10)
                .text(series.name)
                .style("alignment-baseline", "middle");

            // Optional: Interactive legend for toggling visibility (uncomment to use)
            // legend.on("click", () => {
            //     const visible = d3.selectAll(\`path.line-\${i}\`).style("opacity") === "1" ? 0 : 1;
            //     d3.selectAll(\`path.line-\${i}\`).style("opacity", visible);
            //     d3.selectAll(\`circle.series-\${i}\`).style("opacity", visible);
            // });
        });
    </script>
</body>
</html>
HTML

    return $html;
}

=head2 render_multi_series_line_chart_with_interactive_legends

    $html = $chart->render_multi_series_line_chart_with_interactive_legends($data);

Generates HTML and JavaScript code to render a chart of many lines with interactive legends to filter, highlight or modify elements based on legend selections.

Accepts the following arguments:

=over 4

=item * C<$data> - Same format as C<render_multi_series_line_chart_with_tooltips>:
an array reference of C<< { name, data } >> series hashes.

=back

Returns a string containing the complete HTML5 document. Clicking a legend entry
toggles that series' opacity using an C<isVisible> boolean flag in the D3 click
handler (opacity is set to C<isVisible ? 0 : 1> on each click).

=head3 Errors

=over 4

=item * Throws C<Data must be an array of hashes> when C<$data> is not an ARRAY reference.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
    }

    Each element of C<$data> is a hashref with keys C<name> (string) and
    C<data> (arrayref of hashrefs with C<label> and C<value> keys);
    passing C<undef> or a non-arrayref dies.

=head4 Output

    Str -- complete HTML5 document; legend clicks toggle series visibility.
           The C<isVisible> JS variable tracks current visibility state.
           Opacity toggled by C<isVisible ? 0 : 1>.

=cut

sub render_multi_series_line_chart_with_interactive_legends
{
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of hashes' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of hashes' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};

	# Generate JSON for data
	my $json_data = _script_json($data);

	# Generate HTML and D3.js code
	my $html = $self->_preamble();
	$html .= <<"HTML";
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>@{[ $self->_title_html() ]}</title>
    <script@{[ $self->_nonce_attr ]} src="https://d3js.org/d3.v7.min.js"></script>
    <style>
        .tooltip {
            position: absolute;
            background-color: white;
            border: 1px solid #ccc;
            padding: 5px;
            font-size: 12px;
            pointer-events: none;
            opacity: 0;
            transform: translateY(-10px);
            transition: opacity 0.2s ease-in-out, transform 0.2s ease-in-out;
        }
        .legend {
            font-size: 12px;
            cursor: pointer;
        }
        .legend rect {
            stroke-width: 1;
            stroke: #ccc;
        }
    </style>
</head>
<body>
    <h1 style="text-align: center;">@{[ $self->_title_html() ]}</h1>
    <svg id="chart" ${\ $self->_svg_attrs() }></svg>
    <div class="tooltip" id="tooltip"></div>
    <script@{[ $self->_nonce_attr ]}>
        const data = $json_data;
        $ESC_JS

        const svg = d3.select("#chart");
        const tooltip = d3.select("#tooltip");
        const margin = { top: 20, right: 150, bottom: 40, left: 40 };
        const width = $self->{width} - margin.left - margin.right;
        const height = $self->{height} - margin.top - margin.bottom;

        const chart = svg.append("g")
            .attr("transform", `translate(\${margin.left},\${margin.top})`);

        const legendArea = svg.append("g")
            .attr("transform", `translate(\${width + margin.left + 20},\${margin.top})`);

	 // Extract all labels and flatten them into a unique array
        const allLabels = Array.from(new Set(data.flatMap(series => series.data.map(d => d.label))));

        const x = d3.scalePoint()
            .domain(allLabels)
            .range([0, width]);

        const y = d3.scaleLinear()
            .domain([0, d3.max(data.flatMap(series => series.data.map(d => d.value)))])
            .nice()
            .range([height, 0]);

	// Define color scale for series
        const color = d3.scaleOrdinal($CATEGORY10_JS);

        // Add axes
        chart.append("g")
            .call(d3.axisLeft(y));

        chart.append("g")
            .attr("transform", `translate(0,\${height})`)
            .call(d3.axisBottom(x))
            .selectAll("text")
            .attr("transform", "rotate(-45)")
            .style("text-anchor", "end");

        // Draw lines for each series
        data.forEach((series, i) => {
            const line = d3.line()
                .x(d => x(d.label))
                .y(d => y(d.value));

            // Add line
            chart.append("path")
                .datum(series.data)
                .attr("fill", "none")
                .attr("stroke", color(i))
                .attr("stroke-width", 2)
                .attr("class", \`line-\${i}\`)
                .attr("d", line);

            // Add points and tooltips
            chart.selectAll(\`circle.series-\${i}\`)
                .data(series.data)
                .join("circle")
                .attr("class", \`series-\${i}\`)
                .attr("cx", d => x(d.label))
                .attr("cy", d => y(d.value))
                .attr("r", 4)
                .attr("fill", color(i))
                .on("mouseover", (event, d) => {
                    tooltip.style("opacity", 1)
                           .style("transform", "translateY(0)")
                           .html(\`Series: <b>\${esc(series.name)}<\\/b><br>Label: <b>\${esc(d.label)}<\\/b><br>Value: <b>\${esc(d.value)}<\\/b>\`)
                           .style("left", (event.pageX + 10) + "px")
                           .style("top", (event.pageY - 30) + "px");
                })
                .on("mousemove", (event) => {
                    tooltip.style("left", (event.pageX + 10) + "px")
                           .style("top", (event.pageY - 30) + "px");
                })
                .on("mouseout", () => {
                    tooltip.style("opacity", 0)
                           .style("transform", "translateY(-10px)");
                });
        });

        // Add legend with interactivity
        data.forEach((series, i) => {
            const legend = legendArea.append("g")
                .attr("transform", `translate(0, \${i * 20})`)
                .attr("class", "legend")
                .on("click", () => {
                    const isVisible = d3.selectAll(\`path.line-\${i}\`).style("opacity") === "1";

                    // Toggle visibility
                    d3.selectAll(\`path.line-\${i}\`).style("opacity", isVisible ? 0 : 1);
                    d3.selectAll(\`circle.series-\${i}\`).style("opacity", isVisible ? 0 : 1);

                    // Dim legend if series is hidden
                    legend.select("text").style("opacity", isVisible ? 0.5 : 1);
                });

            legend.append("rect")
                .attr("width", 12)
                .attr("height", 12)
                .attr("fill", color(i));

            legend.append("text")
                .attr("x", 20)
                .attr("y", 10)
                .text(series.name)
                .style("alignment-baseline", "middle");
        });
    </script>
</body>
</html>
HTML

    return $html;
}

=head2 render_multi_series_line_chart_snippet

    my $fragment = $chart->render_multi_series_line_chart_snippet(\@series);
    my $fragment = $chart->render_multi_series_line_chart_snippet(\@series, \%opts);
    # $fragment->{svg_id} - the id attribute of the <svg> element
    # $fragment->{html}   - embeddable HTML fragment (style + svg + script)

Generates an embeddable multi-series line chart fragment.  Unlike
C<render_multi_series_line_chart_with_interactive_legends>, this method returns
a bare fragment with no C<< <html> >>, C<< <head> >>, or C<< <body> >> wrapper;
D3.js must be loaded by the host page.

=head3 Arguments

=over 4

=item * C<\@series> - An array reference of series.  Each series is a hash
reference with a C<name> (string) and a C<data> array reference of
C<< { label => Str, value => Num } >> points:

    [
        { name => 'North', data => [ { label => 'Jan', value => 12 }, ... ] },
        { name => 'South', data => [ { label => 'Jan', value =>  8 }, ... ] },
    ]

Series need not share labels: the X domain is the union of every series' labels,
in the order C<x_order> gives.  One line and one set of dots is drawn per series, and a
clickable legend toggles each series on and off.

=item * C<\%opts> - Optional hash reference:

=over 4

=item * C<scheme> (string, default C<'tableau10'>) - D3 categorical colour
scheme (for example C<'category10'>, C<'set2'>, C<'set3'>, C<'paired'>).
C<categorical_schemes()> lists the names, and C<palette()> hands a Perl caller
the colours of one.

=item * C<x_domain> (arrayref of labels, optional) - the X axis, in this order.
Labels the data has and this list does not name follow it, in the order
C<x_order> gives them.  Every line's points are drawn in axis order.  For a
caller whose labels do not sort themselves, such as month names written
C<Jan>, C<Feb>; a name this list has and no series does is an empty place on
the axis.

=item * C<colours> (arrayref of CSS colours, optional) - the colour of each
series, in the order the series are given (C<< ['#1f6fd0', '#e6b800'] >>: the
first series blue, the second yellow).  A series past the end of the list takes
the colour at its place counted round again.  A value that is not a CSS colour
(C<#rrggbb>, a name, C<rgb(...)>) is left out of the list.  It wins over
C<scheme>.  An empty list, or one holding no colour, leaves the scheme in force.

=item * C<x_label> (string, default C<''>) - Label shown below the X axis.

=item * C<y_label> (string, default C<''>) - Label shown beside the Y axis.

=item * C<animated> (boolean, default 0) - If true each line draws itself left
to right by animating its stroke dash offset.  Respects
C<prefers-reduced-motion>.

=item * C<x_order> (C<'auto'>, C<'data'> or C<'sort'>, default C<'auto'>) - the
order of the X domain.  C<'data'> takes the labels in the order they are met,
series by series, as before 0.29.  C<'sort'> sorts them: numerically when every
label is a number, otherwise as strings.  C<'auto'> sorts them when every label
is a number or an ISO 8601 date or date-time (C<2026-01-15>, C<2026-01>,
C<2026-01-15T09:30>), and otherwise keeps the order they are met in, so that
C<Jan>, C<Feb>, C<Mar> stay in the caller's order.  Taken as met, two series of
dates gave an axis such as C<15, 19, 16, 17>.  Whenever the labels are sorted,
each line's points are drawn in the axis order.  The caller's series are not
changed.

=item * C<responsive> (boolean, optional) - SVG responsive sizing override.

=item * C<id> (string, default C<'chart'>) - C<id> of the C<<svg>> element.

=back

=back

Returns C<< { svg_id => 'chart', html => Str } >>.

=head3 Errors

=over 4

=item * Throws C<Data must be an array of series> when C<\@series> is not an
ARRAY reference.

=item * Throws C<Each series must be a hashref with name and data> when a
series is not a hashref, has no C<name>, or has a C<data> that is not an ARRAY
reference.

=item * Throws C<Unknown x_order: E<lt>valueE<gt>> when C<x_order> is not
C<auto>, C<data> or C<sort>.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        series_data => {
            type   => 'arrayref',
            schema => {
                type   => 'hashref',
                schema => {
                    name => { type => 'string' },
                    data => {
                        type   => 'arrayref',
                        schema => {
                            type   => 'hashref',
                            schema => {
                                label => { type => 'string' },
                                value => { type => 'number' },
                            },
                        },
                    },
                },
            },
        },
        opts => {
            type     => 'hashref',
            optional => 1,
            keys     => {
                scheme     => { type => 'string',  optional => 1, default => 'tableau10' },
                x_label    => { type => 'string',  optional => 1, default => '' },
                y_label    => { type => 'string',  optional => 1, default => '' },
                x_order    => { type => 'string',  optional => 1, default => 'auto' },
                animated   => { type => 'boolean', optional => 1, default => 0 },
                responsive => { type => 'boolean', optional => 1 },
                id         => { type => 'string',  optional => 1, default => 'chart' },
            },
        },
    }

=head4 Output

    HashRef -- { svg_id => 'chart', html => Str }

=cut

sub render_multi_series_line_chart_snippet
{
	my $self = shift;
	my $raw  = Params::Get::get_params('series_data', \@_) // {};
	die 'Data must be an array of series' unless ref($raw->{series_data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { series_data => { type => 'arrayref', error_msg => 'Data must be an array of series' } },
		unknown_parameter_handler => 'ignore',
	});
	my $series_data = $raw->{series_data};
	my $opts = {%$raw}; delete $opts->{series_data};
	for my $s (@$series_data) {
		die 'Each series must be a hashref with name and data'
			unless ref($s) eq 'HASH' && defined $s->{name} && ref($s->{data}) eq 'ARRAY';
	}

	my $x_order = $opts->{x_order} // 'auto';
	die "Unknown x_order: $x_order" unless $x_order =~ /\A(?:auto|data|sort)\z/;

	# The x axis is every series' labels.  Taken as they are met, one series
	# after another, two series of dates give an axis that runs 15, 19, 16, 17:
	# so labels that order themselves -- all numbers, or all ISO dates and
	# times -- are sorted, and the points of each line follow the axis.
	# Anything else keeps the order it is met in, which is the order a caller
	# chose (Jan, Feb, Mar).  The labels are strings in the script, so a 1 in
	# one series and a "1" in another are one point, as they are here.
	my $label_of = sub { my $p = shift; ref($p) eq 'HASH' && defined($p->{label}) ? "$p->{label}" : '' };
	my (@labels, %seen);
	for my $s (@$series_data) {
		for my $p (@{ $s->{data} }) {
			my $l = $label_of->($p);
			push @labels, $l unless $seen{$l}++;
		}
	}
	my $all_numeric = @labels && !grep { !looks_like_number($_) || /\A\s*[-+]?(?:nan|inf)/i } @labels;
	my $all_dates   = @labels && !grep {
		!/\A\d{4}-\d{2}(?:-\d{2}(?:[T ]\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[-+]\d{2}:?\d{2})?)?)?\z/
	} @labels;
	my $sorted = 1;
	if ($x_order ne 'data' && $all_numeric) {
		@labels = sort { $a <=> $b } @labels;
	} elsif ($x_order eq 'sort' || ($x_order eq 'auto' && $all_dates)) {
		@labels = sort @labels;
	} else {
		$sorted = 0;
	}

	# x_domain => [...] names the axis outright: those labels first, in that
	# order, then any label the data has that it does not name, in the order
	# the rest of this sub chose.  A caller that writes its own label for a
	# month ("Jan") cannot have the labels sort themselves as dates, so it says
	# the order.
	if (ref($opts->{x_domain}) eq 'ARRAY') {
		my %named;
		my @domain = grep { defined && !$named{$_}++ } map { defined($_) ? "$_" : undef } @{ $opts->{x_domain} };
		push @domain, grep { !$named{$_}++ } @labels;
		@labels = @domain;
		$sorted = 1;
	}
	my %position;
	@position{@labels} = (0 .. $#labels);
	# Copies: the caller's series are not reordered.  Unsorted, each line keeps
	# its points in the order given, as it always has.
	my @drawn = !$sorted ? @$series_data : map {
		my $s = $_;
		+{ %$s, data => [ sort { $position{ $label_of->($a) } <=> $position{ $label_of->($b) } } @{ $s->{data} } ] };
	} @$series_data;

	my $json_data   = _script_json(\@drawn);
	my $labels_json = _script_json(\@labels);

	my $scheme   = $opts->{scheme}   // $DEFAULT_CATEGORICAL_SCHEME;
	my $x_label  = $opts->{x_label} // '';
	my $y_label  = $opts->{y_label} // '';
	my $animated = $opts->{animated} // 0;
	my $svg_id   = _chart_id($opts->{id})       // 'chart';
	my $tip_id   = $svg_id . '_tip';

	# colours => [...] names each series' colour, in series order, and wins over
	# the scheme.  A value a CSS colour cannot hold is dropped, as bar_color's is.
	my @own_colours = grep { defined } map { _css_colour($_) }
		(ref($opts->{colours}) eq 'ARRAY' ? @{ $opts->{colours} } : ());
	my $scheme_js = @own_colours ? _script_json(\@own_colours) : _scheme_js($scheme);

	my $js_esc = \&_js_string;

	my $x_label_esc = $js_esc->($x_label);
	my $y_label_esc = $js_esc->($y_label);

	my $width  = $self->{width};
	my $height = $self->{height};
	my $svg_attrs = ($opts->{responsive} // $self->{responsive})
		? qq{viewBox="0 0 $width $height" width="100%"}
		: qq{width="$width" height="$height"};

	my $margin_right  = 150;  # room for legend
	my $margin_left   = $y_label ? 60 : 45;
	my $margin_top    = 20;
	my $margin_bottom = $x_label ? 60 : 40;
	my $inner_w = $width  - $margin_left - $margin_right;
	my $inner_h = $height - $margin_top  - $margin_bottom;

	my $x_label_block = $x_label ? <<"XLB" : '';
    g.append("text")
        .attr("class","msl-axis-label")
        .attr("x", innerW / 2)
        .attr("y", innerH + (margin.bottom - 10))
        .attr("text-anchor","middle")
        .text("$x_label_esc");
XLB

	my $y_label_block = $y_label ? <<"YLB" : '';
    g.append("text")
        .attr("class","msl-axis-label")
        .attr("transform","rotate(-90)")
        .attr("x", -innerH / 2)
        .attr("y", Math.min(-(margin.left - 14), (function(){ try { return yAxisG.node().getBBox().x; } catch (e) { return 0; } })() - 6))
        .attr("text-anchor","middle")
        .text("$y_label_esc");
YLB

	my $anim_block = $animated ? <<"ANIM" : '';
    var noAnim = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (!noAnim) {
        g.selectAll(".msl-line")
            .each(function() {
                var totalLen = this.getTotalLength();
                d3.select(this)
                    .attr("stroke-dasharray", totalLen)
                    .attr("stroke-dashoffset", totalLen)
                    .transition().duration(1200).ease(d3.easeLinear)
                    .attr("stroke-dashoffset", 0);
            });
    }
ANIM

	my $html = <<"HTML";
<style>
    #$tip_id {
	position:absolute;background:rgba(255,255,255,0.95);border:1px solid #ccc;
	border-radius:4px;padding:6px 10px;font-size:12px;pointer-events:none;
	display:none;line-height:1.6;
    }
    .msl-axis-label{font-size:11px;fill:#555;}
    .msl-line{fill:none;stroke-width:2;}
    .msl-dot{cursor:default;}
    .msl-leg-item{cursor:pointer;}
</style>
<svg id="$svg_id" $svg_attrs></svg>
<div id="$tip_id"></div>
<script@{[ $self->_nonce_attr ]}>
(function(){
    var series = $json_data;
    var margin = {top:$margin_top,right:$margin_right,bottom:$margin_bottom,left:$margin_left};
    var innerW = $inner_w;
    var innerH = $inner_h;
    var svg = d3.select("#$svg_id");
    var g   = svg.append("g").attr("transform","translate("+margin.left+","+margin.top+")");
    var tip = d3.select("#$tip_id");

    function esc(s) {
        return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    }

    var allLabels = $labels_json;
    var allVals   = series.flatMap(function(s){return s.data.map(function(d){return d.value;});});

    var xScale = d3.scalePoint().domain(allLabels).range([0,innerW]);
    var yScale = d3.scaleLinear()
        .domain([Math.min(0,d3.min(allVals)), d3.max(allVals)]).nice()
        .range([innerH,0]);

    var color = d3.scaleOrdinal($scheme_js).domain(series.map(function(s){return s.name;}));

    g.append("g").attr("transform","translate(0,"+innerH+")")
        .call(d3.axisBottom(xScale))
        .selectAll("text").attr("transform","rotate(-45)").style("text-anchor","end");
    var yAxisG = g.append("g").call(d3.axisLeft(yScale).ticks(6));

    $x_label_block
    $y_label_block

    var lineGen = d3.line()
        .x(function(d){return xScale(d.label == null ? "" : String(d.label));})
        .y(function(d){return yScale(d.value);});

    series.forEach(function(s,i){
        g.append("path")
            .datum(s.data)
            .attr("class","msl-line")
            .attr("stroke",color(s.name))
            .attr("d",lineGen);

        g.selectAll(".msl-dot-"+i)
            .data(s.data).join("circle")
            .attr("class","msl-dot msl-dot-"+i)
            .attr("cx",function(d){return xScale(d.label == null ? "" : String(d.label));})
            .attr("cy",function(d){return yScale(d.value);})
            .attr("r",4)
            .attr("fill",color(s.name))
            .on("mouseover",function(event,d){
                tip.style("display","block")
                   .html("<b>"+esc(d.label)+"<\\/b><br\/>"+esc(s.name)+": <b>"+esc(d.value)+"<\\/b>");
            })
            .on("mousemove",function(event){
                tip.style("left",(event.pageX+12)+"px").style("top",(event.pageY-24)+"px");
            })
            .on("mouseout",function(){tip.style("display","none");});
    });

    // Legend
    var legG = svg.append("g")
        .attr("transform","translate("+(margin.left+innerW+12)+","+margin.top+")");
    series.forEach(function(s,i){
        var row = legG.append("g")
            .attr("class","msl-leg-item")
            .attr("transform","translate(0,"+(i*18)+")")
            .on("click",function(){
                var lines = g.selectAll(".msl-line").filter(function(d,j){return j===i;});
                var dots  = g.selectAll(".msl-dot-"+i);
                var vis   = lines.style("opacity") !== "0";
                lines.style("opacity", vis ? 0 : 1);
                dots.style("opacity",  vis ? 0 : 1);
                row.select("text").style("opacity", vis ? 0.4 : 1);
            });
        row.append("rect").attr("width",11).attr("height",11).attr("fill",color(s.name)).attr("rx",2);
        row.append("text").attr("x",15).attr("y",10)
            .style("font-size","11px").style("fill","#444")
            .text(s.name.length>14?s.name.slice(0,13)+"\\u2026":s.name);
    });

    $anim_block
})();
</script>
HTML

	return { svg_id => $svg_id, html => $html };
}

=head2 render_scatter_chart_snippet

    my $fragment = $chart->render_scatter_chart_snippet($data);
    my $fragment = $chart->render_scatter_chart_snippet($data, \%opts);
    # $fragment->{svg_id} - the id attribute of the <svg> element
    # $fragment->{html}   - embeddable HTML fragment (style + svg + script)

Generates an embeddable HTML fragment for a scatter plot with mouseover
tooltips.  Returns a fragment with no C<<!DOCTYPE>>, C<<html>>, C<<head>>, or
C<<body>> wrapper; the caller is responsible for loading D3 in the page.

=head3 Arguments

=over 4

=item * C<$data> - An array reference of data points.  Each point is an array
reference with two required numeric elements (x, y), an optional third hash
reference of extra key/value pairs shown as extra tooltip rows, and an optional
fourth hash reference carrying the C<series> (colour group) and C<size> (bubble
radius) dimensions:

    [$x, $y]          # basic point
    [$x, $y, \%row]   # point with extra tooltip data
    [$x, $y, \%row, { series => 'North', size => 42 }]   # colour and size

=item * C<\%opts> - Optional hash reference:

=over 4

=item * C<id> (string, default C<'scatter_chart'>) - C<id> of the C<<svg>> element.

=item * C<color> (CSS colour or C<'categorical'>, default C<'steelblue'>) -
Fill colour for the data points.  C<'categorical'> uses the Tableau-10 palette.
A value holding anything a CSS colour cannot, such as a quote or C<E<lt>>, is
ignored and the default used.

=item * C<x_label> (string, default C<''>) - Label for the X axis.

=item * C<y_label> (string, default C<''>) - Label for the Y axis.

=item * C<value_label> (string, default C<'Value'>) - Prefix for the tooltip value row.

=item * C<colour_by_series> (boolean, default 0) - Colour each point by its
C<series> value instead of by point index, and draw a legend listing the series
to the right of the plot.  Ignored for points with no C<series> value.

=item * C<scheme> (string, default C<'tableau10'>) - D3 categorical colour
scheme used when C<colour_by_series> is set, for example C<'category10'>,
C<'set2'>, C<'set3'>, or C<'paired'>.
C<categorical_schemes()> lists the names, and C<palette()> hands a Perl caller
the colours of one.

=item * C<series_col> (string, default C<'Series'>) - Row label for the series
value in the tooltip.

=item * C<size_col> (string, default C<'Size'>) - Row label for the size value
in the tooltip.

=item * C<radius_range> (arrayref of two numbers, default C<[3, 15]>) - Pixel
radii mapped from the smallest and largest observed C<size> value.  The mapping
is by area (C<d3.scaleSqrt>), so a point twice as large is drawn with four
times the area.  A point with no C<size> value is drawn at the lower radius.

=item * C<animated> (boolean, default 0) - If true, circles fade in from
opacity 0 on page load (400 ms).  Respects C<prefers-reduced-motion>.

=item * C<responsive> (boolean, default 0) - See C<render_bar_chart_snippet>.

=back

=back

=head3 Return value

A hash reference with C<svg_id> (string) and C<html> (Perl character string).

=head3 Errors

=over 4

=item * Dies with C<'Data must be an array of arrays'> when C<$data> is not an ARRAY ref.

=item * Dies with C<'Each data point must be an array reference'> when an element is not an ARRAY ref.

=item * Dies with C<'Each data point must have at least 2 elements'> when a point has fewer than 2 items.

=item * Dies with C<'X value must be numeric'> when the x element is not a number.

=item * Dies with C<'Y value must be numeric'> when the y element is not a number.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref' },
        opts => {
            type     => 'hashref',
            optional => 1,
            keys     => {
                id          => { type => 'string',  optional => 1 },
                color       => { type => 'string',  optional => 1, default => 'steelblue' },
                x_label     => { type => 'string',  optional => 1, default => '' },
                y_label     => { type => 'string',  optional => 1, default => '' },
                value_label => { type => 'string',  optional => 1, default => 'Value' },
                colour_by_series => { type => 'boolean', optional => 1, default => 0 },
                scheme      => { type => 'string',  optional => 1, default => 'tableau10' },
                series_col  => { type => 'string',  optional => 1, default => '' },
                size_col    => { type => 'string',  optional => 1, default => '' },
                radius_range => { type => 'arrayref', optional => 1, default => [3, 15] },
                animated    => { type => 'boolean', optional => 1, default => 0 },
                responsive  => { type => 'boolean', optional => 1, default => 0 },
            },
        },
    }

    Each element of C<$data> is C<[ Num, Num ]>; a third and a fourth element,
    both hashrefs, are optional.

=head4 Output

    { type => 'hashref' }   # svg_id and html, both strings

=cut

sub render_scatter_chart_snippet
{
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of arrays' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};
	my $opts = {%$raw}; delete $opts->{data};

	my $color            = _css_colour($opts->{color}) // 'steelblue';
	my $x_label          = $opts->{x_label}          // '';
	my $y_label          = $opts->{y_label}          // '';
	my $value_label      = $opts->{value_label}      // 'Value';
	my $animated         = $opts->{animated}         // 0;
	my $colour_by_series = $opts->{colour_by_series} // 0;
	my $scheme           = $opts->{scheme}           // $DEFAULT_CATEGORICAL_SCHEME;
	my $series_col       = $opts->{series_col}       // '';
	my $size_col         = $opts->{size_col}         // '';
	my $radius_range     = $opts->{radius_range}     // [3, 15];

	my $js_esc = \&_js_string;

	# The scheme's colours as a JS array, from the one definition rather than
	# from the spelling of the name.
	my $scheme_js = _scheme_js($scheme);

	my @points;
	for my $pt (@$data) {
		die 'Each data point must be an array reference' unless ref($pt) eq 'ARRAY';
		die 'Each data point must have at least 2 elements' unless scalar(@$pt) >= 2;
		die 'X value must be numeric' unless looks_like_number($pt->[0]);
		die 'Y value must be numeric' unless looks_like_number($pt->[1]);
		my $p = { x => $pt->[0] + 0, y => $pt->[1] + 0 };
		$p->{extra} = $pt->[2] if ref($pt->[2]) eq 'HASH';
		if (ref($pt->[3]) eq 'HASH') {
			$p->{series} = $pt->[3]{series} if defined $pt->[3]{series};
			$p->{size}   = $pt->[3]{size}+0 if defined $pt->[3]{size} && looks_like_number($pt->[3]{size});
		}
		push @points, $p;
	}

	# Collect series names and size range for JS initialisation.
	my %seen_series;
	my @series_names;
	my ($size_min, $size_max);
	for my $p (@points) {
		if (defined $p->{series} && !$seen_series{$p->{series}}++) {
			push @series_names, $p->{series};
		}
		if (defined $p->{size}) {
			$size_min = $p->{size} if !defined $size_min || $p->{size} < $size_min;
			$size_max = $p->{size} if !defined $size_max || $p->{size} > $size_max;
		}
	}
	# Colour and size are independent dimensions: a point may carry both.
	my $has_series = $colour_by_series && @series_names;
	my $has_size   = defined $size_min;

	my $json_data      = _script_json(\@points);
	my $json_series    = _script_json(\@series_names);
	my $x_label_esc    = $js_esc->($x_label);
	my $y_label_esc    = $js_esc->($y_label);
	my $val_label_esc  = $js_esc->($value_label);
	my $series_lbl_esc = $js_esc->($series_col || 'Series');
	my $size_lbl_esc   = $js_esc->($size_col   || 'Size');

	my $is_categorical = ($color eq 'categorical') ? 1 : 0;
	my $color_esc      = ($is_categorical || $has_series) ? 'steelblue' : $js_esc->($color);

	my $svg_id = _chart_id($opts->{id}) // 'scatter_chart';
	my $tip_id = $svg_id . '_tip';
	my $leg_id = $svg_id . '_leg';

	my $width  = $self->{width};
	my $height = $self->{height};

	# Reserve right margin for legend when series colouring is active.
	my $margin_right = $has_series ? 140 : 20;
	my $svg_attrs = ($opts->{responsive} // $self->{responsive})
		? qq{viewBox="0 0 $width $height" width="100%"}
		: qq{width="$width" height="$height"};

	my $margin_bottom = $x_label ? 60 : 40;
	my $margin_left   = $y_label ? 70 : 50;
	my $margin_top    = 20;
	my $inner_w = $width  - $margin_left - $margin_right;
	my $inner_h = $height - $margin_top  - $margin_bottom;

	# Color initialisation JS.
	my $color_init_js;
	if ($has_series) {
		$color_init_js = "var seriesNames = $json_series;\n"
			. "    var color = d3.scaleOrdinal(${scheme_js}).domain(seriesNames);";
	} elsif ($is_categorical) {
		$color_init_js = 'var color = d3.scaleOrdinal(' . _default_scheme_js() . ').domain(data.map(function(d,i){return i;}));';
	} else {
		$color_init_js = "var color = function() { return \"$color_esc\"; };";
	}

	# Size scale JS (bubble mode).
	my $r_min = $radius_range->[0] // 3;
	my $r_max = $radius_range->[1] // 15;
	my $size_init_js = '';
	my $radius_js    = '5';
	if ($has_size && defined $size_min) {
		my $smin = $size_min + 0;
		my $smax = $size_max + 0;
		$size_init_js = "var rScale = d3.scaleSqrt().domain([$smin,$smax]).range([$r_min,$r_max]).clamp(true);";
		$radius_js    = 'function(d){return d.size!=null?rScale(d.size):' . $r_min . ';}';
	}

	# Series colouring: color by d.series; fallback to default.
	my $fill_js = $has_series
		? 'function(d){return d.series!=null?color(d.series):"' . $color_esc . '";}'
		: 'function(d,i){return color(i);}';

	my $anim_block = $animated ? <<"ANIM" : '';
    var noAnim = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (!noAnim) {
        circles.attr("opacity", 0)
            .transition()
            .duration(400)
            .delay(function(d, i) { return i * 10; })
            .attr("opacity", 0.8);
    } else {
        circles.attr("opacity", 0.8);
    }
ANIM

	my $x_label_block = $x_label ? <<"XLB" : '';
    g.append("text")
        .attr("class", "sc-axis-label")
        .attr("x", $inner_w / 2)
        .attr("y", $inner_h + ($margin_bottom - 10))
        .attr("text-anchor", "middle")
        .text("$x_label_esc");
XLB

	my $y_label_block = $y_label ? <<"YLB" : '';
    g.append("text")
        .attr("class", "sc-axis-label")
        .attr("transform", "rotate(-90)")
        .attr("x", -$inner_h / 2)
        .attr("y", Math.min(-($margin_left - 15), (function(){ try { return yAxisG.node().getBBox().x; } catch (e) { return 0; } })() - 6))
        .attr("text-anchor", "middle")
        .text("$y_label_esc");
YLB

	# Legend block (only when colour_by_series is true and we have series names).
	my $legend_block = $has_series ? <<"LEG" : '';
    var legendG = svg.append("g")
        .attr("transform","translate(" + ($margin_left + $inner_w + 12) + "," + $margin_top + ")");
    var seriesNamesForLeg = $json_series;
    seriesNamesForLeg.forEach(function(name, i){
        var row = legendG.append("g").attr("transform","translate(0," + (i*18) + ")");
        row.append("rect").attr("width",11).attr("height",11).attr("fill",color(name)).attr("rx",2);
        row.append("text").attr("x",15).attr("y",10).style("font-size","11px").style("fill","#444")
            .text(name.length>14?name.slice(0,13)+"\\u2026":name);
    });
LEG

	my $series_tip_js = $has_series
		? 'if(d.series!=null){tipHtml+="<br>"+esc("' . $js_esc->($series_col || 'Series') . '")+": "+esc(String(d.series));}'
		: '';
	my $size_tip_js = $has_size
		? 'if(d.size!=null){tipHtml+="<br>"+esc("' . $js_esc->($size_col || 'Size') . '")+": "+esc(String(d.size));}'
		: '';

	my $html = <<"HTML";
<style>
    #$tip_id {
	position: absolute;
	background: rgba(255,255,255,0.95);
	border: 1px solid #ccc;
	border-radius: 4px;
	padding: 6px 10px;
	font-size: 12px;
	pointer-events: none;
	display: none;
	line-height: 1.6;
    }
    .sc-circle { cursor: default; }
    .sc-axis-label { font-size: 11px; fill: #555; }
</style>
<svg id="$svg_id" $svg_attrs></svg>
<div id="$tip_id"></div>
<script@{[ $self->_nonce_attr ]}>
(function() {
    var data = $json_data;
    var margin = { top: $margin_top, right: $margin_right, bottom: $margin_bottom, left: $margin_left };
    var innerW = $inner_w;
    var innerH = $inner_h;
    var valLabel = "$val_label_esc";
    $color_init_js
    $size_init_js

    function esc(s) {
        return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    }

    var svg = d3.select("#$svg_id");
    var tip = d3.select("#$tip_id");

    var g = svg.append("g")
        .attr("transform", "translate(" + margin.left + "," + margin.top + ")");

    var xExt = d3.extent(data, function(d) { return d.x; });
    var yExt = d3.extent(data, function(d) { return d.y; });
    var xPad = (xExt[1] - xExt[0]) * 0.05 || 1;
    var yPad = (yExt[1] - yExt[0]) * 0.05 || 1;

    var xScale = d3.scaleLinear()
        .domain([xExt[0] - xPad, xExt[1] + xPad])
        .range([0, innerW]);

    var yScale = d3.scaleLinear()
        .domain([yExt[0] - yPad, yExt[1] + yPad])
        .nice()
        .range([innerH, 0]);

    g.append("g")
        .attr("transform", "translate(0," + innerH + ")")
        .call(d3.axisBottom(xScale).ticks(6));

    var yAxisG = g.append("g")
        .call(d3.axisLeft(yScale).ticks(6));

    var circles = g.selectAll(".sc-circle")
        .data(data)
        .join("circle")
        .attr("class", "sc-circle")
        .attr("cx", function(d) { return xScale(d.x); })
        .attr("cy", function(d) { return yScale(d.y); })
        .attr("r", $radius_js)
        .attr("fill", $fill_js)
        .attr("stroke", "white")
        .attr("stroke-width", 0.5)
        .on("mouseover", function(event, d) {
            var tipHtml = "<b>" + esc(String(d.x)) + "<\\/b>, <b>" + esc(String(d.y)) + "<\\/b>";
            if (d.extra) {
                Object.entries(d.extra).forEach(function(kv) {
                    tipHtml += "<br>" + esc(kv[0]) + ": " + esc(kv[1]);
                });
            }
            $series_tip_js
            $size_tip_js
            tip.html(tipHtml)
               .style("display", "block")
               .style("left", (event.pageX + 12) + "px")
               .style("top",  (event.pageY - 24) + "px");
        })
        .on("mousemove", function(event) {
            tip.style("left", (event.pageX + 12) + "px")
               .style("top",  (event.pageY - 24) + "px");
        })
        .on("mouseout", function() {
            tip.style("display", "none");
        });

$anim_block$x_label_block$y_label_block$legend_block})();
</script>
HTML

	return { svg_id => $svg_id, html => $html };
}

=head2 render_table_snippet

    my $fragment = $chart->render_table_snippet($data);
    my $fragment = $chart->render_table_snippet($data, \%opts);
    # $fragment->{table_id} - the id attribute of the <table> element
    # $fragment->{html}     - embeddable HTML fragment (style + table + script)

Generates an embeddable HTML fragment for a sortable, filterable data table.
Returns a fragment with no page-shell wrapper; the caller loads D3 if needed.

=head3 Arguments

=over 4

=item * C<$data> - An array reference of row array references.  The first row
is treated as the header row.  Every subsequent row must have the same number
of columns as the header.

    [ ['Name', 'Value', 'Category'],   # header
      ['Alpha',   300,  'A'],
      ['Beta',    150,  'B'],
    ]

=item * C<\%opts> - Optional hash reference:

=over 4

=item * C<id> (string, default C<'data_table'>) - C<id> of the C<<table>> element.

=item * C<sortable> (boolean, default 1) - If true, clicking a column header
sorts the table by that column (toggle ascending/descending).

=item * C<caption> (string, default C<''>) - Optional C<<caption>> element text.

=back

=back

=head3 Return value

A hash reference with C<table_id> (string) and C<html> (Perl character string).
Note: returns C<table_id>, not C<svg_id>, because this method renders an HTML
table rather than an SVG chart.

=head3 Errors

=over 4

=item * Dies with C<'Data must be an array of arrays'> when C<$data> is not an ARRAY ref.

=item * Dies with C<'Data must have at least one row (header row)'> when C<$data> is empty.

=item * Dies with C<'Each row must be an array reference'> when a row is not an ARRAY ref.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref', min => 1, schema => { type => 'arrayref' } },
        opts => {
            type     => 'hashref',
            optional => 1,
            keys     => {
                id       => { type => 'string',  optional => 1, default => 'data_table' },
                sortable => { type => 'boolean', optional => 1, default => 1 },
                caption  => { type => 'string',  optional => 1, default => '' },
            },
        },
    }

    The first row is the header; every row has the same number of cells.

=head4 Output

    { type => 'hashref' }   # table_id and html, both strings

=cut

sub render_table_snippet
{
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of arrays' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of arrays' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};
	my $opts = {%$raw}; delete $opts->{data};
	die 'Data must have at least one row (header row)' unless @$data;
	die 'Each row must be an array reference'      unless ref($data->[0]) eq 'ARRAY';

	my $sortable = exists($opts->{sortable}) ? $opts->{sortable} : 1;
	my $caption  = $opts->{caption} // '';
	my $table_id = _chart_id($opts->{id}) // 'data_table';

	my $js_esc = \&_js_string;

	my $html_esc = sub {
		my $s = shift // '';
		$s =~ s/&/&amp;/g;
		$s =~ s/</&lt;/g;
		$s =~ s/>/&gt;/g;
		return $s;
	};

	my $headers = $data->[0];
	my @rows    = @{$data}[1 .. $#$data];

	for my $row (@rows) {
		die 'Each row must be an array reference' unless ref($row) eq 'ARRAY';
	}

	my $json_data = _script_json([
		map {
			my @row = @$_;
			\@row
		} @$data
	]);

	my $caption_html = $caption
		? '<caption>' . $html_esc->($caption) . '</caption>'
		: '';

	my $sort_th_class   = $sortable ? ' class="dt-sortable"' : '';
	my $sort_cursor_css = $sortable ? 'cursor:pointer; user-select:none;' : '';

	my @th_cells = map { '<th' . $sort_th_class . '>' . $html_esc->($_) . '</th>' } @$headers;
	my $thead_html = '<tr>' . join('', @th_cells) . '</tr>';

	my @tbody_rows;
	for my $row (@rows) {
		my @tds = map { '<td>' . $html_esc->($_) . '</td>' } @$row;
		push @tbody_rows, '<tr>' . join('', @tds) . '</tr>';
	}
	my $tbody_html = join("\n    ", @tbody_rows);

	my $sort_script = $sortable ? <<"SORT" : '';
    var sortState = { col: -1, asc: true };
    var tbody = table.select('tbody');
    table.selectAll('th.dt-sortable').on('click', function(event, colIdx) {
        if (sortState.col === colIdx) {
            sortState.asc = !sortState.asc;
        } else {
            sortState.col = colIdx;
            sortState.asc = true;
        }
        var rows = tbody.selectAll('tr').data();
        rows.sort(function(a, b) {
            var va = a[colIdx], vb = b[colIdx];
            var na = parseFloat(va), nb = parseFloat(vb);
            if (!isNaN(na) && !isNaN(nb)) { va = na; vb = nb; }
            if (va < vb) return sortState.asc ? -1 : 1;
            if (va > vb) return sortState.asc ?  1 : -1;
            return 0;
        });
        tbody.selectAll('tr').data(rows).join('tr')
            .selectAll('td').data(function(d) { return d.slice(1); }).join('td')
            .text(function(d) { return d; });
        table.selectAll('th.dt-sortable')
            .attr('data-sort', function(d, i) {
                return i === sortState.col ? (sortState.asc ? 'asc' : 'desc') : null;
            });
    });
SORT

	my $html = <<"HTML";
<style>
    #$table_id {
	border-collapse: collapse;
	width: 100%;
	font-size: 13px;
    }
    #$table_id caption { font-weight: bold; margin-bottom: 6px; text-align: left; }
    #$table_id th, #$table_id td { border: 1px solid #ccc; padding: 6px 10px; text-align: left; }
    #$table_id th { background: #f5f5f5; $sort_cursor_css }
    #$table_id th[data-sort="asc"]::after  { content: " \\25B2"; font-size: 10px; }
    #$table_id th[data-sort="desc"]::after { content: " \\25BC"; font-size: 10px; }
    #$table_id tr:nth-child(even) { background: #fafafa; }
    #$table_id tr:hover { background: #f0f4ff; }
</style>
<table id="$table_id">
    $caption_html<thead>
    $thead_html</thead>
    <tbody>
    $tbody_html</tbody>
</table>
<script@{[ $self->_nonce_attr ]}>
(function() {
    var allData = $json_data;
    var table = d3.select("#$table_id");
    var headers = allData[0];
$sort_script})();
</script>
HTML

	return { table_id => $table_id, html => $html };
}

=head2 render_stacked_bar_snippet

    my $result = $chart->render_stacked_bar_snippet(\@rows, \%opts);

Generates an embeddable stacked bar chart (no page shell, no CDN tag).

Each element of C<\@rows> is a hashref with three keys named by C<opts>:
C<cat_col> (the X-axis grouping), C<seg_col> (the stacking segment), and
C<val_col> (the numeric measure).  Multiple rows sharing the same
cat+seg combination are summed.

The segments are stacked, and coloured, in the order the rows first name
them.  On a vertical chart, when a category name is wider than its bar's
band the names are drawn at 45 degrees, and the plot gives up as much room
below it as they need (it keeps at least 40% of the height).

Accepted C<\%opts> keys:

=over 4

=item * C<cat_col> (string, default C<'cat'>) - row key for the X-axis category.

=item * C<seg_col> (string, default C<'seg'>) - row key for the stacking segment.

=item * C<val_col> (string, default C<'val'>) - row key for the numeric value.

=item * C<orient> (string C<'v'> or C<'h'>, default C<'v'>) - bar orientation.

=item * C<scheme> (string, default C<'tableau10'>) - D3 categorical colour scheme.
Supported: C<tableau10>, C<category10>, C<set2>, C<set3>, C<paired> - the names
C<categorical_schemes()> returns, whose colours C<palette()> makes available to
Perl.

=item * C<x_label> (string, optional) - axis label shown below the category axis.

=item * C<sort> (string, optional) - sort categories: C<'value'> (desc total)
or C<'label'> (alpha).

=item * C<id> (string, optional) - override the default C<svg_id> value.

=item * C<responsive> (boolean, optional) - SVG responsive sizing override.

=back

Returns C<{ svg_id =E<gt> 'stacked_bar', html =E<gt> Str }>.

=head3 Errors

=over 4

=item * Throws C<Data must be an array of hashes> when C<$data> is not an ARRAY reference.

=item * Throws C<Each data point must be a hash reference> when a row is not a hashref.

=item * Throws C<Value must be numeric> when a value field is not a number.

=item * Throws C<orient must be 'v' or 'h'> for an invalid C<orient> value.

=item * Throws C<sort must be 'value' or 'label'> for an invalid C<sort> value.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => {
            type   => 'arrayref',
            schema => {
                type   => 'hashref',
                schema => {
                    cat => { type => 'string' },
                    seg => { type => 'string' },
                    val => { type => 'number' },
                },
            },
        },
        opts => {
            type     => 'hashref',
            optional => 1,
            keys     => {
                cat_col  => { type => 'string',  optional => 1, default => 'cat' },
                seg_col  => { type => 'string',  optional => 1, default => 'seg' },
                val_col  => { type => 'string',  optional => 1, default => 'val' },
                orient   => { type => 'string',  optional => 1, default => 'v' },
                scheme   => { type => 'string',  optional => 1, default => 'tableau10' },
                x_label  => { type => 'string',  optional => 1, default => '' },
                sort     => { type => 'string',  optional => 1 },
                id       => { type => 'string',  optional => 1, default => 'stacked_bar' },
                responsive => { type => 'boolean', optional => 1 },
            },
        },
    }

    The row keys shown are the defaults of C<cat_col>, C<seg_col> and
    C<val_col>.

=head4 Output

    HashRef -- { svg_id => Str, html => Str }

=cut

sub render_stacked_bar_snippet
{
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of hashes' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of hashes' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};
	my $opts = {%$raw}; delete $opts->{data};

	my $cat_col = $opts->{cat_col} // 'cat';
	my $seg_col = $opts->{seg_col} // 'seg';
	my $val_col = $opts->{val_col} // 'val';
	my $orient  = $opts->{orient}  // 'v';
	my $scheme  = _scheme_name($opts->{scheme});
	my $x_label = $opts->{x_label} // '';
	my $sort_by = $opts->{sort};
	my $schemes_js = $self->_schemes_js('var');
	my $default_js = _default_scheme_js();

	die "orient must be 'v' or 'h'"
		unless $orient eq 'v' || $orient eq 'h';
	die "sort must be 'value' or 'label'"
		if defined($sort_by) && $sort_by ne 'value' && $sort_by ne 'label';

	my (%cats_seen, %segs_seen, %pivot, @cat_order, @seg_order);
	for my $row (@$data) {
		die 'Each data point must be a hash reference' unless ref($row) eq 'HASH';
		die "Value must be numeric" unless looks_like_number($row->{$val_col} // 'x');
		my ($cat, $seg, $val) = ($row->{$cat_col} // '', $row->{$seg_col} // '', $row->{$val_col} + 0);
		push @cat_order, $cat unless $cats_seen{$cat}++;
		push @seg_order, $seg unless $segs_seen{$seg}++;
		$pivot{$cat}{$seg} = ($pivot{$cat}{$seg} // 0) + $val;
	}

	# In the order the data first names them: keys() would give a new order,
	# so new colours, on every run.
	my @segs = @seg_order;
	my @cats = @cat_order;

	if (defined $sort_by && $sort_by eq 'label') {
		@cats = sort @cats;
	} elsif (defined $sort_by && $sort_by eq 'value') {
		@cats = sort {
			my ($ta, $tb) = (0, 0);
			$ta += ($pivot{$a}{$_} // 0) for @segs;
			$tb += ($pivot{$b}{$_} // 0) for @segs;
			$tb <=> $ta
		} @cats;
	}

	my @rows = map {
		my $cat = $_;
		my %r = (cat => $cat);
		$r{$_} = ($pivot{$cat}{$_} // 0) for @segs;
		\%r
	} @cats;

	my $json_data = _script_json(\@rows);
	my $json_segs = _script_json(\@segs);

	my $js_esc = \&_js_string;

	my $x_label_esc = $js_esc->($x_label);
	my $svg_id  = _chart_id($opts->{id}) // 'stacked_bar';
	my $tip_id  = $svg_id . '_tip';
	my $width   = $self->{width};
	my $height  = $self->{height};
	my $svg_attrs = ($opts->{responsive} // $self->{responsive})
		? qq{viewBox="0 0 $width $height" width="100%"}
		: qq{width="$width" height="$height"};

	my $is_v          = ($orient eq 'v') ? 1 : 0;
	my $margin_top    = 20;
	my $margin_right  = 130;
	my $margin_bottom = $is_v ? ($x_label ? 60 : 40) : 40;
	my $margin_left   = $is_v ? 55 : 130;
	my $inner_w       = $width  - $margin_left - $margin_right;
	my $inner_h       = $height - $margin_top  - $margin_bottom;
	my $legend_x      = $margin_left + $inner_w + 12;

	my $x_fit_js = $is_v
		? _x_label_fit_js($svg_id, 'data.map(function(d){return d.cat;})', 0.2, (length($x_label) ? 1 : 0), $height)
		: "    var rotateX = false;\n";

	my $x_label_block = $x_label ? <<"XLB" : '';
    g.append("text")
        .attr("class","sb-axis-label")
        .attr("x", innerW / 2)
        .attr("y", innerH + (margin.bottom - 10))
        .attr("text-anchor","middle")
        .text("$x_label_esc");
XLB

	my ($scales_js, $axes_js, $rect_attrs_js);
	if ($is_v) {
		$scales_js = <<'SCALES';
    var xScale = d3.scaleBand()
        .domain(data.map(function(d){return d.cat;}))
        .range([0, innerW]).padding(0.2);
    var yScale = d3.scaleLinear()
        .domain([0, d3.max(stackedData[stackedData.length-1], function(d){return d[1];})])
        .nice().range([innerH, 0]);
SCALES
		$axes_js = <<'AXES';
    var xAxisG = g.append("g").attr("class","sb-x-axis")
        .attr("transform","translate(0,"+innerH+")").call(d3.axisBottom(xScale));
    if (rotateX) xAxisG.selectAll("text").attr("transform","rotate(-45)").style("text-anchor","end");
    g.append("g").attr("class","sb-y-axis").call(d3.axisLeft(yScale).ticks(6));
AXES
		$rect_attrs_js = <<'RECTS';
            .attr("x",      function(d){return xScale(d.data.cat);})
            .attr("y",      function(d){return yScale(d[1]);})
            .attr("height", function(d){return Math.max(0, yScale(d[0]) - yScale(d[1]));})
            .attr("width",  xScale.bandwidth())
RECTS
	} else {
		$scales_js = <<'SCALES';
    var yScale = d3.scaleBand()
        .domain(data.map(function(d){return d.cat;}))
        .range([0, innerH]).padding(0.2);
    var xScale = d3.scaleLinear()
        .domain([0, d3.max(stackedData[stackedData.length-1], function(d){return d[1];})])
        .nice().range([0, innerW]);
SCALES
		$axes_js = <<'AXES';
    g.append("g").attr("class","sb-x-axis")
        .attr("transform","translate(0,"+innerH+")").call(d3.axisBottom(xScale).ticks(6));
    g.append("g").attr("class","sb-y-axis").call(d3.axisLeft(yScale));
AXES
		$rect_attrs_js = <<'RECTS';
            .attr("y",      function(d){return yScale(d.data.cat);})
            .attr("x",      function(d){return xScale(d[0]);})
            .attr("width",  function(d){return Math.max(0, xScale(d[1]) - xScale(d[0]));})
            .attr("height", yScale.bandwidth())
RECTS
	}

	my $html = <<"HTML";
<style>
    #$tip_id {
	position:absolute;background:rgba(255,255,255,0.95);border:1px solid #ccc;
	border-radius:4px;padding:6px 10px;font-size:12px;pointer-events:none;
	display:none;line-height:1.6;
    }
    .sb-axis-label{font-size:11px;fill:#555;}
    .sb-legend-item{cursor:pointer;}
</style>
<svg id="$svg_id" $svg_attrs></svg>
<div id="$tip_id"></div>
<script@{[ $self->_nonce_attr ]}>
(function(){
    var data = $json_data;
    $ESC_JS
    var segs = $json_segs;
    var margin = {top:$margin_top,right:$margin_right,bottom:$margin_bottom,left:$margin_left};
    var innerW = $inner_w;
    var innerH = $inner_h;
    $schemes_js
    var color = d3.scaleOrdinal(SCHEMES['$scheme'] || $default_js).domain(segs);
    var hidden = {};
    var svg = d3.select("#$svg_id");
    var g = svg.append("g").attr("transform","translate("+margin.left+","+margin.top+")");
    var tip = d3.select("#$tip_id");
    var stackFn = d3.stack().order(d3.stackOrderNone).offset(d3.stackOffsetNone);
    var stackedData = stackFn.keys(segs)(data);
$x_fit_js    $scales_js
    $axes_js
    $x_label_block
    function redraw(){
        var vis = segs.filter(function(s){return !hidden[s];});
        var sd = stackFn.keys(vis)(data);
        var layers = g.selectAll(".sb-layer").data(sd, function(d){return d.key;});
        var entered = layers.enter().append("g").attr("class","sb-layer")
            .attr("fill",function(d){return color(d.key);});
        entered.merge(layers)
            .selectAll(".sb-rect").data(function(d){return d;})
            .join("rect").attr("class","sb-rect")
            $rect_attrs_js
            .on("mouseover",function(event,d){
                var seg = d3.select(this.parentNode).datum().key;
                tip.style("display","block")
                   .html("<b>"+esc(d.data.cat)+"<\\/b><br\/>"+esc(seg)+": "+(d[1]-d[0]));
            })
            .on("mousemove",function(event){
                tip.style("left",(event.offsetX+12)+"px").style("top",(event.offsetY-28)+"px");
            })
            .on("mouseout",function(){tip.style("display","none");});
        layers.exit().remove();
    }
    redraw();
    var legend = svg.append("g").attr("transform","translate($legend_x,$margin_top)");
    segs.forEach(function(seg,i){
        var item = legend.append("g").attr("class","sb-legend-item")
            .attr("transform","translate(0,"+(i*20)+")")
            .on("click",function(){
                hidden[seg] = !hidden[seg];
                d3.select(this).select("rect").attr("opacity",hidden[seg]?0.3:1);
                d3.select(this).select("text").attr("opacity",hidden[seg]?0.4:1);
                redraw();
            });
        item.append("rect").attr("width",12).attr("height",12).attr("y",-10)
            .attr("fill",color(seg));
        item.append("text").attr("x",16).attr("font-size","11px").attr("fill","#333")
            .text(seg);
    });
})();
</script>
HTML

	return { svg_id => $svg_id, html => $html };
}

# _x_label_fit_js($svg_id, $domain_js, $padding, $has_title, $height) -> JS
#
# Category names along a band axis that are wider than their band run into
# each other.  A probe axis measures the widest; when one does not fit, the
# names are drawn at 45 degrees (rotateX), and the bottom margin is widened by
# taking from the plot, which keeps at least 40% of the height, so they and the
# axis title stay inside the chart.  In a hidden SVG nothing measures, and the
# names stay level as before.
sub _x_label_fit_js
{
	my ($svg_id, $domain_js, $padding, $has_title, $height) = @_;

	my $title_room = $has_title ? 22 : 0;
	return <<"JS";
    var rotateX = false;
    (function() {
        var dom = $domain_js;
        var probe = d3.select("#$svg_id").append("g")
            .call(d3.axisBottom(d3.scaleBand().domain(dom).range([0, innerW]).padding($padding)));
        var widest = 0;
        probe.selectAll("text").each(function() {
            try { widest = Math.max(widest, this.getComputedTextLength()); } catch (e) { }
        });
        probe.remove();
        var step = dom.length ? innerW / dom.length : innerW;
        if (widest + 4 <= step) return;
        rotateX = true;
        var want  = Math.ceil(widest * Math.SQRT1_2) + 20 + $title_room;
        var spare = Math.max(0, innerH - 0.4 * $height);
        var grow  = Math.min(Math.max(0, want - margin.bottom), spare);
        margin.bottom += grow;
        innerH        -= grow;
    })();
JS
}

=head2 render_combo_snippet

    my $result = $chart->render_combo_snippet(\@rows, \%opts);

Generates an embeddable combo chart: bars for one measure on the left Y
axis, a line for another measure on the right Y axis, sharing the same
X (category) axis.
  When a category name is wider than its band the names are
drawn at 45 degrees, with room made for them below the plot.
Each element of C<\@rows> is a hashref with at least three keys named by
C<opts>: C<x_col> (X-axis label), C<bar_col> (bar measure), and
C<line_col> (line measure).

Accepted C<\%opts> keys:

=over 4

=item * C<x_col> (string, default C<'x'>) - row key for the X-axis label.

=item * C<bar_col> (string, default C<'bar_val'>) - row key for the bar measure.

=item * C<line_col> (string, default C<'line_val'>) - row key for the line measure.

=item * C<bar_label> (string, default C<'Bar'>) - legend/axis label for bars.

=item * C<line_label> (string, default C<'Line'>) - legend/axis label for line.

=item * C<bar_color> (string, optional CSS colour, default C<'steelblue'>) - bar fill.
A value holding anything a CSS colour cannot, such as a quote or C<E<lt>>, is
ignored and the default used.

=item * C<line_color> (string, optional CSS colour, default C<'#e15759'>) - line stroke.
Checked as C<bar_color> is.

=item * C<scheme> (string, optional) - a categorical scheme, as
C<categorical_schemes()> lists them.  The bars take its first colour and the
line its second, as C<colour_at($scheme, 0)> and C<colour_at($scheme, 1)>.
C<bar_color> and C<line_color> still win when given.  Any other name is
ignored and the defaults used.

=item * C<id> (string, optional) - override the default C<svg_id> value.

=item * C<responsive> (boolean, optional) - SVG responsive sizing override.

=back

Returns C<{ svg_id =E<gt> 'combo_chart', html =E<gt> Str }>.

=head3 Errors

=over 4

=item * Throws C<Data must be an array of hashes> when C<$data> is not an ARRAY reference.

=item * Throws C<Each data point must be a hash reference> when a row is not a hashref.

=item * Throws C<Bar value must be numeric> when a bar value field is not a number.

=item * Throws C<Line value must be numeric> when a line value field is not a number.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => {
            type   => 'arrayref',
            schema => {
                type   => 'hashref',
                schema => {
                    x        => { type => 'string' },
                    bar_val  => { type => 'number' },
                    line_val => { type => 'number' },
                },
            },
        },
        opts => {
            type     => 'hashref',
            optional => 1,
            keys     => {
                x_col      => { type => 'string',  optional => 1, default => 'x' },
                bar_col    => { type => 'string',  optional => 1, default => 'bar_val' },
                line_col   => { type => 'string',  optional => 1, default => 'line_val' },
                bar_label  => { type => 'string',  optional => 1, default => 'Bar' },
                line_label => { type => 'string',  optional => 1, default => 'Line' },
                bar_color  => { type => 'string',  optional => 1, default => 'steelblue' },
                line_color => { type => 'string',  optional => 1, default => '#e15759' },
                scheme     => { type => 'string',  optional => 1 },
                id         => { type => 'string',  optional => 1, default => 'combo_chart' },
                responsive => { type => 'boolean', optional => 1 },
            },
        },
    }

    The row keys shown are the defaults of C<x_col>, C<bar_col> and
    C<line_col>.

=head4 Output

    HashRef -- { svg_id => Str, html => Str }

=cut

sub render_combo_snippet
{
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of hashes' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of hashes' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};
	my $opts = {%$raw}; delete $opts->{data};

	my $x_col      = $opts->{x_col}      // 'x';
	my $bar_col    = $opts->{bar_col}     // 'bar_val';
	my $line_col   = $opts->{line_col}    // 'line_val';
	my $bar_label  = $opts->{bar_label}   // 'Bar';
	my $line_label = $opts->{line_label}  // 'Line';
	# A scheme gives both colours at once -- its first for the bars, its second
	# for the line -- so a combo matches the other charts of a page drawn with
	# the same scheme.  An explicit colour still wins, and a name that is not a
	# scheme leaves the defaults, as an unknown colour does.
	my $scheme = $opts->{scheme};
	my ($scheme_bar, $scheme_line) = (defined($scheme) && !ref($scheme) && exists($CATEGORICAL_SCHEMES{$scheme}))
		? @{ $CATEGORICAL_SCHEMES{$scheme}{colours} }[0, 1]
		: ('steelblue', '#e15759');
	my $bar_color  = _css_colour($opts->{bar_color})  // $scheme_bar;
	my $line_color = _css_colour($opts->{line_color}) // $scheme_line;

	my @points;
	for my $row (@$data) {
		die 'Each data point must be a hash reference' unless ref($row) eq 'HASH';
		die 'Bar value must be numeric'  unless looks_like_number($row->{$bar_col}  // 'x');
		die 'Line value must be numeric' unless looks_like_number($row->{$line_col} // 'x');
		push @points, {
			x    => defined($row->{$x_col}) ? "$row->{$x_col}" : '',
			bar  => $row->{$bar_col}  + 0,
			line => $row->{$line_col} + 0,
		};
	}

	my $json_data = _script_json(\@points);

	my $js_esc = \&_js_string;

	my $bar_label_esc  = $js_esc->($bar_label);
	my $line_label_esc = $js_esc->($line_label);
	my $bar_color_esc  = $js_esc->($bar_color);
	my $line_color_esc = $js_esc->($line_color);

	my $svg_id  = _chart_id($opts->{id}) // 'combo_chart';
	my $tip_id  = $svg_id . '_tip';
	my $width   = $self->{width};
	my $height  = $self->{height};
	my $svg_attrs = ($opts->{responsive} // $self->{responsive})
		? qq{viewBox="0 0 $width $height" width="100%"}
		: qq{width="$width" height="$height"};

	my $margin_top    = 20;
	my $margin_right  = 70;
	my $margin_bottom = 55;
	my $margin_left   = 60;
	my $inner_w = $width  - $margin_left - $margin_right;
	my $inner_h = $height - $margin_top  - $margin_bottom;

	my $html = <<"HTML";
<style>
    #$tip_id {
	position:absolute;background:rgba(255,255,255,0.95);border:1px solid #ccc;
	border-radius:4px;padding:6px 10px;font-size:12px;pointer-events:none;
	display:none;line-height:1.6;
    }
    .cc-axis-label{font-size:11px;fill:#555;}
    .cc-dot{cursor:default;}
</style>
<svg id="$svg_id" $svg_attrs></svg>
<div id="$tip_id"></div>
<script@{[ $self->_nonce_attr ]}>
(function(){
    var data = $json_data;
    $ESC_JS
    var margin = {top:$margin_top,right:$margin_right,bottom:$margin_bottom,left:$margin_left};
    var innerW = $inner_w;
    var innerH = $inner_h;
    var barLabel  = "$bar_label_esc";
    var lineLabel = "$line_label_esc";
    var barColor  = "$bar_color_esc";
    var lineColor = "$line_color_esc";
    var svg = d3.select("#$svg_id");
    var g = svg.append("g").attr("transform","translate("+margin.left+","+margin.top+")");
    var tip = d3.select("#$tip_id");
@{[ _x_label_fit_js($svg_id, 'data.map(function(d){return d.x;})', 0.25, 1, $height) ]}
    var xScale = d3.scaleBand()
        .domain(data.map(function(d){return d.x;}))
        .range([0, innerW]).padding(0.25);
    var yLeft = d3.scaleLinear()
        .domain([0, d3.max(data,function(d){return d.bar;})]).nice()
        .range([innerH, 0]);
    var yRight = d3.scaleLinear()
        .domain([d3.min(data,function(d){return d.line;}), d3.max(data,function(d){return d.line;})])
        .nice().range([innerH, 0]);

    var xAxisG = g.append("g").attr("class","cc-x-axis")
        .attr("transform","translate(0,"+innerH+")").call(d3.axisBottom(xScale));
    if (rotateX) xAxisG.selectAll("text").attr("transform","rotate(-45)").style("text-anchor","end");
    var yAxisG = g.append("g").attr("class","cc-y-left").call(d3.axisLeft(yLeft).ticks(6));
    g.append("g").attr("class","cc-y-right")
        .attr("transform","translate("+innerW+",0)").call(d3.axisRight(yRight).ticks(6));

    // Left axis label
    g.append("text").attr("class","cc-axis-label")
        .attr("transform","rotate(-90)")
        .attr("x",-innerH/2).attr("y",Math.min(-(margin.left-15), (function(){ try { return yAxisG.node().getBBox().x; } catch (e) { return 0; } })() - 6))
        .attr("text-anchor","middle").text(barLabel);
    // Right axis label
    svg.append("text").attr("class","cc-axis-label")
        .attr("transform","rotate(90)")
        .attr("x",(margin.top+innerH/2)).attr("y",-(margin.left+innerW+margin.right-15))
        .attr("text-anchor","middle").text(lineLabel);
    // X axis label
    g.append("text").attr("class","cc-axis-label")
        .attr("x",innerW/2).attr("y",innerH+(margin.bottom-12))
        .attr("text-anchor","middle").text(barLabel+" vs "+lineLabel);

    // Bars
    g.selectAll(".cc-bar").data(data).join("rect")
        .attr("class","cc-bar")
        .attr("x",function(d){return xScale(d.x);})
        .attr("y",function(d){return yLeft(d.bar);})
        .attr("width",xScale.bandwidth())
        .attr("height",function(d){return innerH - yLeft(d.bar);})
        .attr("fill",barColor).attr("opacity",0.8)
        .on("mouseover",function(event,d){
            tip.style("display","block")
               .html("<b>"+esc(d.x)+"<\\/b><br\/>"+esc(barLabel)+": "+d.bar+"<br\/>"+esc(lineLabel)+": "+d.line);
        })
        .on("mousemove",function(event){
            tip.style("left",(event.offsetX+12)+"px").style("top",(event.offsetY-28)+"px");
        })
        .on("mouseout",function(){tip.style("display","none");});

    // Line path
    var line = d3.line()
        .x(function(d){return xScale(d.x) + xScale.bandwidth()/2;})
        .y(function(d){return yRight(d.line);});
    g.append("path").datum(data)
        .attr("fill","none").attr("stroke",lineColor).attr("stroke-width",2.5)
        .attr("d",line);

    // Dots
    g.selectAll(".cc-dot").data(data).join("circle")
        .attr("class","cc-dot")
        .attr("cx",function(d){return xScale(d.x) + xScale.bandwidth()/2;})
        .attr("cy",function(d){return yRight(d.line);})
        .attr("r",4).attr("fill",lineColor).attr("stroke","#fff").attr("stroke-width",1.5)
        .on("mouseover",function(event,d){
            tip.style("display","block")
               .html("<b>"+esc(d.x)+"<\\/b><br\/>"+esc(barLabel)+": "+d.bar+"<br\/>"+esc(lineLabel)+": "+d.line);
        })
        .on("mousemove",function(event){
            tip.style("left",(event.offsetX+12)+"px").style("top",(event.offsetY-28)+"px");
        })
        .on("mouseout",function(){tip.style("display","none");});

    // Legend
    var lg = svg.append("g").attr("transform","translate("+(margin.left+8)+","+(margin.top+8)+")");
    lg.append("rect").attr("width",12).attr("height",12).attr("fill",barColor).attr("opacity",0.8);
    lg.append("text").attr("x",16).attr("y",10).attr("font-size","11px").attr("fill","#333").text(barLabel);
    var lg2 = svg.append("g").attr("transform","translate("+(margin.left+8)+","+(margin.top+26)+")");
    lg2.append("line").attr("x1",0).attr("y1",6).attr("x2",12).attr("y2",6)
        .attr("stroke",lineColor).attr("stroke-width",2.5);
    lg2.append("circle").attr("cx",6).attr("cy",6).attr("r",4).attr("fill",lineColor);
    lg2.append("text").attr("x",16).attr("y",10).attr("font-size","11px").attr("fill","#333").text(lineLabel);
})();
</script>
HTML

	return { svg_id => $svg_id, html => $html };
}

=head2 render_treemap_snippet

    my $result = $chart->render_treemap_snippet(\@rows_or_tree, \%opts);

Generates an embeddable treemap (no page shell, no CDN tag).
Leaf area is proportional to the numeric measure.

Accepts two data formats:

=over 4

=item * B<Flat path> (arrayref of hashrefs): each row must have a C<path>
key (e.g. C<'Root/A/X'>) and a C<value> key.  The module converts this
to a D3 stratify hierarchy in JS.  Override the path separator with
C<opts-E<gt>{path_sep}>.

=item * B<Nested tree> (hashref): a pre-built D3-compatible hierarchy
with C<name>/C<children>/C<value> structure.  Passed directly to
C<d3.hierarchy()>.

=back

B<Colour by value.>  A flat row, or a node of the tree, may also carry
C<color_value>, a second number that colours its tile: the area says how much
and the colour says how well -- sales sized by revenue and coloured by margin.
As soon as one tile has one, every tile is shaded from the sequential
C<color_scheme> over the smallest to the largest C<color_value>, in place of
its top-level group's colour; a tile without one is grey.  The tooltip gives
the value under C<color_label>, a legend at the foot of the chart gives the
range, and labels on light tiles are drawn dark.  When every tile has the same
value they all take the middle of the scheme.

    ->render_treemap_snippet([
        { path => 'All/North', value => 1200, color_value => 0.18 },
        { path => 'All/South', value =>  800, color_value => 0.05 },
    ], { color_scheme => 'Blues', color_label => 'Margin' });

Accepted C<\%opts> keys:

=over 4

=item * C<path_sep> (string, default C<'/'>)  - path separator (flat format only).

=item * C<scheme> (string, default C<'tableau10'>) - D3 categorical colour scheme.
Supported: C<tableau10>, C<category10>, C<set2>, C<set3>, C<paired> - the names
C<categorical_schemes()> returns, whose colours C<palette()> makes available to
Perl.

=item * C<label> (boolean, default C<1>) - show node labels inside cells.

=item * C<color_scheme> (string, default C<'YlOrRd'>) - the sequential scheme
tiles are coloured from when they carry C<color_value>: C<YlOrRd>, C<Blues>,
C<Greens>, C<Purples>, C<RdPu> or C<YlGnBu>, as for C<render_heatmap_snippet>.
Not read when no tile has a C<color_value>.

=item * C<color_label> (string, default C<'Colour'>) - what C<color_value>
measures, for the tooltip and the legend.

=item * C<id> (string, optional) - override the default C<svg_id> value.

=item * C<responsive> (boolean, optional) - SVG responsive sizing override.

=back

Returns C<{ svg_id =E<gt> 'treemap', html =E<gt> Str }>.

=head3 Errors

=over 4

=item * Throws C<Data must be an array of hashes or a hash tree>
when C<$data> is neither an ARRAY nor a HASH reference.

=item * Throws C<Each flat row must be a hash reference> when a flat row is not a hashref.

=item * Throws C<Each flat row must have a 'path' key> when a flat row lacks C<path>.

=item * Throws C<Each flat row must have a numeric 'value' key> when a value is not numeric.

=item * Throws C<Each flat row's 'color_value' must be numeric> when a flat
row's C<color_value> is defined but not a finite number.

=item * Throws C<Each node's 'color_value' must be numeric> when a node of the
tree has a C<color_value> that is defined but not a finite number.

=item * Throws C<Unknown color_scheme: E<lt>nameE<gt>> when a tile has a
C<color_value> and C<color_scheme> is not one of the sequential schemes.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => {
            type   => 'arrayref | hashref',
            schema => {
                type   => 'hashref',
                schema => {
                    path  => { type => 'string' },
                    value => { type => 'number' },
                },
            },
        },
        opts => {
            type     => 'hashref',
            optional => 1,
            keys     => {
                path_sep => { type => 'string',  optional => 1, default => '/' },
                scheme   => { type => 'string',  optional => 1, default => 'tableau10' },
                label    => { type => 'boolean', optional => 1, default => 1 },
                color_scheme => { type => 'string', optional => 1, default => 'YlOrRd' },
                color_label  => { type => 'string', optional => 1, default => 'Colour' },
                id       => { type => 'string',  optional => 1, default => 'treemap' },
                responsive => { type => 'boolean', optional => 1 },
            },
        },
    }

    The C<schema> is that of a flat-path row; a hashref is a nested tree.
    A row or node may also have a C<color_value>, a number other than C<Inf>
    or C<NaN>.

=head4 Output

    HashRef -- { svg_id => Str, html => Str }

=cut

sub render_treemap_snippet
{
	my $self  = shift;
	my $first = @_ ? $_[0] : undef;
	my $raw;
	# A lone hashref argument is valid treemap data (hash tree), not named args
	if (ref($first) eq 'HASH' && @_ == 1) {
		$raw = { data => $first };
	} else {
		$raw = Params::Get::get_params('data', \@_) // {};
	}
	die 'Data must be an array of hashes or a hash tree'
		unless ref($raw->{data}) eq 'ARRAY' || ref($raw->{data}) eq 'HASH';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => ['arrayref', 'hashref'], error_msg => 'Data must be an array of hashes or a hash tree' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};
	my $opts = {%$raw}; delete $opts->{data};

	my $path_sep = $opts->{path_sep} // '/';
	my $scheme   = _scheme_name($opts->{scheme});
	my $label    = exists($opts->{label}) ? ($opts->{label} ? 1 : 0) : 1;
	my $schemes_js = $self->_schemes_js('var');
	my $default_js = _default_scheme_js();

	my $js_esc = \&_js_string;

	# A tile may carry a second measure, color_value, which shades it instead of
	# the colour of its top-level group: the area says how much, the colour how
	# well (sales sized by revenue, coloured by margin).  It is on as soon as one
	# tile has one; a tile without one is grey.
	my $by_value = 0;
	my $check_cv = sub {
		my ($node, $what) = @_;
		return unless defined $node->{color_value};
		die "Each ${what}'s 'color_value' must be numeric"
			unless looks_like_number($node->{color_value}) && $node->{color_value} !~ /\A\s*[-+]?(?:nan|inf)/i;
		$by_value = 1;
	};

	my ($json_data, $build_js);
	if (ref($data) eq 'ARRAY') {
		for my $row (@$data) {
			die 'Each flat row must be a hash reference' unless ref($row) eq 'HASH';
			die "Each flat row must have a 'path' key"  unless exists $row->{path};
			die "Each flat row must have a numeric 'value' key"
				unless looks_like_number($row->{value} // 'x');
			$check_cv->($row, 'flat row');
		}
		my @flat = map {
			+{ path => "$_->{path}", value => $_->{value} + 0,
			   (defined $_->{color_value} ? (color_value => $_->{color_value} + 0) : ()) }
		} @$data;
		$json_data = _script_json(\@flat);
		my $sep_esc = $js_esc->($path_sep);
		$build_js = <<"BUILDJS";
    var sep = "$sep_esc";
    var nodeMap = {};
    rawData.forEach(function(r){
        var parts = r.path.split(sep);
        var id = r.path;
        if(!nodeMap[id]){ nodeMap[id] = {id:id, value:r.value, color_value:r.color_value}; }
        for(var i = parts.length-1; i >= 1; i--){
            var pid = parts.slice(0,i).join(sep);
            if(!nodeMap[pid]){ nodeMap[pid] = {id:pid, value:0}; }
        }
        var root0 = parts[0];
        if(!nodeMap[root0]){ nodeMap[root0] = {id:root0, value:0}; }
    });
    var nodes = Object.values(nodeMap).map(function(n){
        var parts = n.id.split(sep);
        return {id:n.id, parentId: parts.length>1 ? parts.slice(0,parts.length-1).join(sep) : null, value:n.value, color_value:n.color_value};
    });
    var root = d3.stratify().id(function(d){return d.id;})
        .parentId(function(d){return d.parentId;})(nodes)
        .sum(function(d){return d.value || 0;})
        .sort(function(a,b){return b.value - a.value;});
BUILDJS
	} else {
		# The tree's leaves are what is drawn, but any node's colour value is
		# checked: a bad one is the caller's mistake wherever it is.
		my @todo = ($data);
		while (my $node = shift @todo) {
			next unless ref($node) eq 'HASH';
			$check_cv->($node, 'node');
			push @todo, @{ $node->{children} } if ref($node->{children}) eq 'ARRAY';
		}
		$json_data = _script_json($data);
		$build_js = <<'BUILDJS';
    var root = d3.hierarchy(rawData)
        .sum(function(d){return d.value || 0;})
        .sort(function(a,b){return b.value - a.value;});
BUILDJS
	}

	my $svg_id = _chart_id($opts->{id}) // 'treemap';
	my $tip_id = $svg_id . '_tip';
	my $width  = $self->{width};
	my $height = $self->{height};
	my $svg_attrs = ($opts->{responsive} // $self->{responsive})
		? qq{viewBox="0 0 $width $height" width="100%"}
		: qq{width="$width" height="$height"};

	# Coloured by value: the tiles leave room at the foot for a legend that
	# says which colour is which number.
	my ($fill_js, $cv_tip_js, $legend_js, $layout_h) = (<<'FILL', '', '', $height);
    function fillOf(d){
        var anc = d; while(anc.depth > 1){ anc = anc.parent; }
        return color(anc.id || anc.data.name || "");
    }
FILL
	if ($by_value) {
		my $color_scheme = $opts->{color_scheme} // 'YlOrRd';
		die "Unknown color_scheme: $color_scheme"
			unless exists $SEQUENTIAL_SCHEMES{$color_scheme};
		my $interp    = $SEQUENTIAL_SCHEMES{$color_scheme};
		my $cv_label  = $js_esc->($opts->{color_label} // 'Colour');
		my $grad_id   = "${svg_id}_cgrad";
		my $legend_h  = 34;
		$layout_h     = $height - $legend_h;
		my $leg_y     = $height - $legend_h + 10;
		my $leg_x     = $width - 190;
		$fill_js = <<"FILL";
    var colorLabel = "$cv_label";
    function cvOf(d){
        var v = d.data ? d.data.color_value : undefined;
        return (v === null || v === undefined || !isFinite(v)) ? null : +v;
    }
    var cvals = root.leaves().map(cvOf).filter(function(v){ return v !== null; });
    var cext  = cvals.length ? d3.extent(cvals) : [0, 1];
    // One value shades every tile alike, from the middle of the scheme.
    if (cext[0] === cext[1]) { cext = [cext[0] - 1, cext[1] + 1]; }
    var cscale = d3.scaleSequential($interp).domain(cext);
    function fillOf(d){
        var v = cvOf(d);
        return v === null ? "#ccc" : cscale(v);
    }
FILL
		$cv_tip_js = '(cvOf(d) !== null ? "<br\/>"+esc(colorLabel)+": "+esc(cvOf(d)) : "")';
		$legend_js = <<"LEGEND";
    var defs = svg.append("defs");
    var grad = defs.append("linearGradient").attr("id","$grad_id");
    d3.range(0, 1.0001, 0.1).forEach(function(t){
        grad.append("stop").attr("offset",(t*100)+"%")
            .attr("stop-color",cscale(cext[0] + t*(cext[1]-cext[0])));
    });
    var leg = svg.append("g").attr("class","tm-legend")
        .attr("transform","translate($leg_x,$leg_y)");
    leg.append("text").attr("x",-6).attr("y",9).attr("text-anchor","end")
        .attr("font-size","11px").attr("fill","#555").text(colorLabel);
    leg.append("rect").attr("width",180).attr("height",10)
        .attr("fill","url(#$grad_id)");
    var fmt = d3.format("~g");
    leg.append("text").attr("x",0).attr("y",22).attr("font-size","10px")
        .attr("fill","#555").text(fmt(cext[0]));
    leg.append("text").attr("x",180).attr("y",22).attr("text-anchor","end")
        .attr("font-size","10px").attr("fill","#555").text(fmt(cext[1]));
LEGEND
	}

	# Labels are white.  Coloured by value they are dark on the light tiles a
	# sequential scheme starts from, where white cannot be read.
	my $label_fill = $by_value
		? q{function(d){ return d3.lab(fillOf(d)).l > 65 ? "#333" : "#fff"; }}
		: q{"#fff"};
	my $label_block = $label ? <<"LBLJS" : '';
        cell.append("text")
            .attr("class","tm-label")
            .attr("x",4).attr("y",14)
            .attr("font-size","11px")
            .attr("fill",$label_fill)
            .text(function(d){
                var w = d.x1 - d.x0, h = d.y1 - d.y0;
                if(w < 24 || h < 14){ return ""; }
                var name = d.id ? d.id.split(sep||"/").pop() : (d.data.name||"");
                return name;
            })
            .each(function(d){
                var w = d.x1 - d.x0 - 6;
                var self2 = d3.select(this);
                var text = self2.text();
                while(self2.node().getComputedTextLength && self2.node().getComputedTextLength() > w && text.length > 1){
                    text = text.slice(0,-1);
                    self2.text(text + "\\u2026");
                }
            });
LBLJS

	my $html = <<"HTML";
<style>
    #$tip_id {
	position:absolute;background:rgba(255,255,255,0.95);border:1px solid #ccc;
	border-radius:4px;padding:6px 10px;font-size:12px;pointer-events:none;
	display:none;line-height:1.6;
    }
    .tm-cell{stroke:#fff;stroke-width:1;}
    .tm-label{pointer-events:none;}
</style>
<svg id="$svg_id" $svg_attrs></svg>
<div id="$tip_id"></div>
<script@{[ $self->_nonce_attr ]}>
(function(){
    var rawData = $json_data;
    $ESC_JS
    $schemes_js
    var color = d3.scaleOrdinal(SCHEMES['$scheme'] || $default_js);
    var sep = "${\$js_esc->($path_sep)}";
    var svg = d3.select("#$svg_id");
    var tip = d3.select("#$tip_id");
    $build_js
    $fill_js
    var layout = d3.treemap().tile(d3.treemapSquarify)
        .size([$width, $layout_h]).paddingOuter(2).paddingInner(1)(root);
    var leaves = root.leaves();
    var cell = svg.selectAll(".tm-cell-g")
        .data(leaves).join("g").attr("class","tm-cell-g")
        .attr("transform",function(d){return "translate("+d.x0+","+d.y0+")";});
    cell.append("rect")
        .attr("class","tm-cell")
        .attr("width",function(d){return Math.max(0,d.x1-d.x0);})
        .attr("height",function(d){return Math.max(0,d.y1-d.y0);})
        .attr("fill",fillOf)
        .on("mouseover",function(event,d){
            var name = d.id ? d.id.split(sep).pop() : (d.data.name||"");
            tip.style("display","block")
               .html("<b>"+esc(name)+"<\\/b><br\/>"+d.value${\ ($cv_tip_js ? "+$cv_tip_js" : '')});
        })
        .on("mousemove",function(event){
            tip.style("left",(event.offsetX+12)+"px").style("top",(event.offsetY-28)+"px");
        })
        .on("mouseout",function(){tip.style("display","none");});
    $label_block
    $legend_js
})();
</script>
HTML

	return { svg_id => $svg_id, html => $html };
}

=head2 render_histogram_snippet

    my $result = $chart->render_histogram_snippet(\@values, \%opts);

Generates an embeddable frequency histogram (no page shell, no CDN tag).
C<\@values> is an arrayref of numeric scalars (already extracted and
coerced by the caller).

Accepted C<\%opts> keys:

=over 4

=item * C<bins> (integer or C<undef>, default C<20>) - number of bins.
Pass C<undef> for automatic bin count using Sturges' rule:
C<ceil(log2(n) + 1)>.  Ignored when C<binned> is set.

=item * C<binned> (boolean, default 0) - treat C<$data> as pre-computed bins
rather than as raw values.  Each element is a hashref with a C<count> and
either a C<label> or a numeric C<lo>/C<hi> pair from which the label C<[lo,hi)>
is derived:

    { label => '[0,10)', count => 3 }
    { lo => 10, hi => 20, count => 5 }

The caller owns the binning, so C<d3.bin()> is never called: one bar is drawn
per entry, in the order supplied, and the supplied counts are authoritative.

The bin labels are drawn rotated.  The plot gives up as much room as they need,
up to half the chart's height and a quarter of its width, so that they and
C<x_label> do not overlap and stay inside the chart.

=item * C<scheme> (string, optional) - D3 categorical colour scheme (for example
C<'tableau10'> or C<'category10'>) whose first colour is used as the bar fill
when C<color> is not given.
That colour is C<colour_at($scheme, 0)>, so a caller shading the same data by
hand starts from the same colour the bars do.

=item * C<x_label> (string, optional) - label shown below the X axis.

=item * C<color> (string, default C<'steelblue'>) - bar fill colour.
A value holding anything a CSS colour cannot, such as a quote or C<E<lt>>, is
ignored and the default used.

=item * C<id> (string, optional) - override the default C<svg_id> value.

=item * C<responsive> (boolean, optional) - SVG responsive sizing override.

=back

Returns C<{ svg_id =E<gt> 'histogram', html =E<gt> Str }>.

=head3 Errors

=over 4

=item * Throws C<Data must be an array of numeric values> when C<$data> is
not an ARRAY reference.

=item * Throws C<Each value must be numeric> when any element is non-numeric.

=item * Throws C<bins must be a positive integer> when C<bins> is defined
but not a positive integer.

=item * Throws C<Data must contain at least one bin> when C<binned> is set and
C<$data> holds no bins.

=item * Throws C<Each pre-binned entry must be a hash reference> when a
pre-binned element is not a hashref.

=item * Throws C<Bin count must be numeric> when a pre-binned C<count> is
missing or not numeric.

=item * Throws C<Bin count must not be negative> when a pre-binned C<count> is
negative.

=item * Throws C<Each pre-binned entry must have a label or numeric lo and hi>
when a pre-binned entry has neither a C<label> nor a numeric C<lo>/C<hi> pair.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        data => { type => 'arrayref', schema => { type => 'number' } },
        opts => {
            type     => 'hashref',
            optional => 1,
            keys     => {
                bins    => { type => 'integer', optional => 1, default => 20 },
                binned  => { type => 'boolean', optional => 1, default => 0 },
                x_label => { type => 'string',  optional => 1, default => '' },
                color   => { type => 'string',  optional => 1, default => 'steelblue' },
                scheme  => { type => 'string',  optional => 1 },
                id      => { type => 'string',  optional => 1, default => 'histogram' },
                responsive => { type => 'boolean', optional => 1 },
            },
        },
    }

    With C<binned> set, each element is a hashref as described above.

=head4 Output

    HashRef -- { svg_id => Str, html => Str }

=cut

# _render_histogram_binned($self, \@bins, \%opts)
# Internal helper for the binned => 1 path of render_histogram_snippet.
# $bins: [ {label=>'[0,10)',count=>N}, ... ] or [ {lo=>0,hi=>10,count=>N}, ... ]
sub _render_histogram_binned
{
	my ($self, $bins, $opts) = @_;

	my $js_esc = \&_js_string;

	die 'Data must contain at least one bin' unless @$bins;

	my @norm;
	for my $b (@$bins) {
		die 'Each pre-binned entry must be a hash reference'
			unless ref($b) eq 'HASH';
		die 'Bin count must be numeric'
			unless defined($b->{count}) && looks_like_number($b->{count});
		die 'Bin count must not be negative' unless $b->{count} + 0 >= 0;

		my $lo = (defined($b->{lo}) && looks_like_number($b->{lo})) ? $b->{lo} + 0 : undef;
		my $hi = (defined($b->{hi}) && looks_like_number($b->{hi})) ? $b->{hi} + 0 : undef;

		my $label = $b->{label};
		if(!defined($label) || !length($label)) {
			die 'Each pre-binned entry must have a label or numeric lo and hi'
				unless defined($lo) && defined($hi);
			$label = sprintf('[%g,%g)', $lo, $hi);
		}

		push @norm, { label => "$label", count => $b->{count} + 0 };
	}

	my $json_data = _script_json(\@norm);

	my $x_label   = $opts->{x_label} // '';
	my $svg_id    = _chart_id($opts->{id})      // 'histogram';
	my $tip_id    = $svg_id . '_tip';
	my $width     = $self->{width};
	my $height    = $self->{height};
	my $svg_attrs = ($opts->{responsive} // $self->{responsive})
		? qq{viewBox="0 0 $width $height" width="100%"}
		: qq{width="$width" height="$height"};

	my $margin_bottom = $x_label ? 60 : 40;
	my $margin_left   = 55;
	my $margin_top    = 20;
	my $margin_right  = 20;
	my $inner_w = $width  - $margin_left - $margin_right;
	my $inner_h = $height - $margin_top  - $margin_bottom;

	my $x_label_esc = $js_esc->($x_label);

	# The rotated tick labels hang below the axis and out to its left by however
	# long they are, which is only known once they are drawn, so the script
	# measures them and takes the room out of the plot.  This is what keeps the
	# axis label clear of them.
	#
	# The label also carries its font as attributes, because an SVG saved from the
	# page leaves the stylesheet behind.
	my $x_label_room = $x_label ? 24 : 4;

	# Bar fill: an explicit colour wins, otherwise the first colour of the
	# requested D3 categorical scheme, otherwise the default colour.
	my $fill_js = '"steelblue"';
	my $colour = _css_colour($opts->{color});
	if(defined $colour) {
		$fill_js = '"' . $js_esc->($colour) . '"';
	} elsif(defined $opts->{scheme}) {
		# The scheme's first colour, which is the one colour_at($scheme, 0)
		# reports to a Perl caller colouring the same data by hand.
		$fill_js = _scheme_js($opts->{scheme}) . '[0]';
	}

	my $x_label_block = $x_label ? <<"XLB" : '';
    g.append("text")
        .attr("class","hg-axis-label")
        .attr("font-size","11px")
        .attr("font-family","sans-serif")
        .attr("x", innerW / 2)
        .attr("y", innerH + (margin.bottom - 10))
        .attr("text-anchor","middle")
        .text("$x_label_esc");
XLB

	my $html = <<"HTML";
<style>
    #$tip_id {
	position:absolute;background:rgba(255,255,255,0.95);border:1px solid #ccc;
	border-radius:4px;padding:6px 10px;font-size:12px;pointer-events:none;
	display:none;line-height:1.6;
    }
    .hg-axis-label{font-size:11px;fill:#555;}
    .hg-bar{cursor:default;}
</style>
<svg id="$svg_id" $svg_attrs></svg>
<div id="$tip_id"></div>
<script@{[ $self->_nonce_attr ]}>
(function(){
    var bins = $json_data;
    var margin = {top:$margin_top,right:$margin_right,bottom:$margin_bottom,left:$margin_left};
    var innerW = $inner_w;
    var innerH = $inner_h;
    var svg = d3.select("#$svg_id");
    var g = svg.append("g").attr("transform","translate("+margin.left+","+margin.top+")");
    var tip = d3.select("#$tip_id");

    function esc(s) {
        return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    }

    var xScale = d3.scaleBand()
        .domain(bins.map(function(d){return d.label;}))
        .range([0, innerW])
        .padding(0.05);

    var xAxis = g.append("g").attr("class","hg-x-axis");
    function drawXAxis() {
        xAxis.attr("transform","translate(0,"+innerH+")")
            .call(d3.axisBottom(xScale))
            .selectAll("text")
            .attr("transform","rotate(-45)")
            .style("text-anchor","end");
    }
    drawXAxis();

    var axisBox = xAxis.node().getBBox();
    margin.bottom = Math.max(margin.bottom, Math.min(Math.ceil(axisBox.height) + $x_label_room, $height / 2));
    margin.left   = Math.max(margin.left,   Math.min(Math.ceil(-axisBox.x) + 4, $width / 4));
    innerW = $width  - margin.left - margin.right;
    innerH = $height - margin.top  - margin.bottom;
    g.attr("transform","translate("+margin.left+","+margin.top+")");
    xScale.range([0, innerW]);
    drawXAxis();

    var yScale = d3.scaleLinear()
        .domain([0, d3.max(bins, function(d){return d.count;})]).nice()
        .range([innerH, 0]);

    g.append("g").attr("class","hg-y-axis").call(d3.axisLeft(yScale).ticks(6));

    $x_label_block
    g.selectAll(".hg-bar").data(bins).join("rect")
        .attr("class","hg-bar")
        .attr("x",function(d){return xScale(d.label);})
        .attr("y",function(d){return yScale(d.count);})
        .attr("width",xScale.bandwidth())
        .attr("height",function(d){return innerH - yScale(d.count);})
        .attr("fill",$fill_js)
        .on("mouseover",function(event,d){
            tip.style("display","block")
               .html("<b>"+esc(d.label)+"<\\/b><br\/>Count: "+d.count);
        })
        .on("mousemove",function(event){
            tip.style("left",(event.offsetX+12)+"px").style("top",(event.offsetY-28)+"px");
        })
        .on("mouseout",function(){tip.style("display","none");});
})();
</script>
HTML

	return { svg_id => $svg_id, html => $html };
}

sub render_histogram_snippet
{
	my $self = shift;
	my $raw  = Params::Get::get_params('data', \@_) // {};
	die 'Data must be an array of numeric values' unless ref($raw->{data}) eq 'ARRAY';
	Params::Validate::Strict::validate_strict({
		args   => $raw,
		schema => { data => { type => 'arrayref', error_msg => 'Data must be an array of numeric values' } },
		unknown_parameter_handler => 'ignore',
	});
	my $data = $raw->{data};
	my $opts = {%$raw}; delete $opts->{data};

	# Pre-binned path: the caller has already computed the bins.
	if ($opts->{binned}) {
		return $self->_render_histogram_binned($data, $opts);
	}

	my $bins_opt = exists($opts->{bins}) ? $opts->{bins} : 20;
	if (defined $bins_opt) {
		die 'bins must be a positive integer'
			unless looks_like_number($bins_opt) && $bins_opt == int($bins_opt) && $bins_opt >= 1;
	}

	my @values;
	for my $v (@$data) {
		die 'Each value must be numeric' unless looks_like_number($v // 'x');
		push @values, $v + 0;
	}

	my $json_data = _script_json(\@values);

	my $js_esc = \&_js_string;

	my $x_label = $opts->{x_label} // '';
	my $color   = _css_colour($opts->{color}) // 'steelblue';

	my $x_label_esc = $js_esc->($x_label);
	my $color_esc   = $js_esc->($color);

	my $svg_id  = _chart_id($opts->{id}) // 'histogram';
	my $tip_id  = $svg_id . '_tip';
	my $width   = $self->{width};
	my $height  = $self->{height};
	my $svg_attrs = ($opts->{responsive} // $self->{responsive})
		? qq{viewBox="0 0 $width $height" width="100%"}
		: qq{width="$width" height="$height"};

	my $margin_top    = 20;
	my $margin_right  = 20;
	my $margin_bottom = $x_label ? 60 : 40;
	my $margin_left   = 55;
	my $inner_w = $width  - $margin_left - $margin_right;
	my $inner_h = $height - $margin_top  - $margin_bottom;

	my $bins_js = defined($bins_opt)
		? "var numBins = $bins_opt;"
		: 'var numBins = Math.ceil(Math.log2(values.length) + 1);';

	my $x_label_block = $x_label ? <<"XLB" : '';
    g.append("text")
        .attr("class","hg-axis-label")
        .attr("x", innerW / 2)
        .attr("y", innerH + (margin.bottom - 10))
        .attr("text-anchor","middle")
        .text("$x_label_esc");
XLB

	my $html = <<"HTML";
<style>
    #$tip_id {
	position:absolute;background:rgba(255,255,255,0.95);border:1px solid #ccc;
	border-radius:4px;padding:6px 10px;font-size:12px;pointer-events:none;
	display:none;line-height:1.6;
    }
    .hg-axis-label{font-size:11px;fill:#555;}
    .hg-bar{cursor:default;}
</style>
<svg id="$svg_id" $svg_attrs></svg>
<div id="$tip_id"></div>
<script@{[ $self->_nonce_attr ]}>
(function(){
    var values = $json_data;
    var margin = {top:$margin_top,right:$margin_right,bottom:$margin_bottom,left:$margin_left};
    var innerW = $inner_w;
    var innerH = $inner_h;
    $bins_js
    var svg = d3.select("#$svg_id");
    var g = svg.append("g").attr("transform","translate("+margin.left+","+margin.top+")");
    var tip = d3.select("#$tip_id");

    var xScale = d3.scaleLinear()
        .domain([d3.min(values), d3.max(values)]).nice()
        .range([0, innerW]);

    var binner = d3.bin().domain(xScale.domain()).thresholds(xScale.ticks(numBins));
    var bins = binner(values);

    var yScale = d3.scaleLinear()
        .domain([0, d3.max(bins, function(d){return d.length;})]).nice()
        .range([innerH, 0]);

    g.append("g").attr("class","hg-x-axis")
        .attr("transform","translate(0,"+innerH+")").call(d3.axisBottom(xScale));
    g.append("g").attr("class","hg-y-axis").call(d3.axisLeft(yScale).ticks(6));

    $x_label_block
    g.selectAll(".hg-bar").data(bins).join("rect")
        .attr("class","hg-bar")
        .attr("x",function(d){return xScale(d.x0)+1;})
        .attr("y",function(d){return yScale(d.length);})
        .attr("width",function(d){return Math.max(0, xScale(d.x1)-xScale(d.x0)-2);})
        .attr("height",function(d){return innerH - yScale(d.length);})
        .attr("fill","$color_esc")
        .on("mouseover",function(event,d){
            tip.style("display","block")
               .html("<b>"+d.x0.toFixed(2)+" \\u2013 "+d.x1.toFixed(2)+"<\\/b><br\/>Count: "+d.length);
        })
        .on("mousemove",function(event){
            tip.style("left",(event.offsetX+12)+"px").style("top",(event.offsetY-28)+"px");
        })
        .on("mouseout",function(){tip.style("display","none");});
})();
</script>
HTML

	return { svg_id => $svg_id, html => $html };
}

# The definition of one scheme, by name, or a die that names what was asked for.
sub _categorical_scheme
{
	my $scheme = shift;

	die 'Unknown scheme: ' . (defined($scheme) ? $scheme : '(none)')
		unless defined($scheme) && exists($CATEGORICAL_SCHEMES{$scheme});

	return $CATEGORICAL_SCHEMES{$scheme};
}

# A scheme's colours as JavaScript source: a literal array, in the scheme's
# order, built from the one definition.  The snippets inline this rather than a
# d3.scheme* expression, so the browser draws the numbers palette() handed a
# map, and an upgrade of d3 cannot change a chart's colours.
sub _scheme_colours_js
{
	my $scheme = shift;

	return '[' . join(', ', map { "'$_'" } @{_categorical_scheme($scheme)->{colours}}) . ']';
}

# The colours of a scheme as a JS array, or the default scheme's for a name that
# is not one.  The snippets used to capitalise the name they were handed and
# look up the expression that spelling produced, which turned a name they did
# not know into an undefined function in the browser; drawing with the
# documented default is what the snippets that look their scheme up in a table
# have always done.
sub _scheme_js
{
	my $scheme = shift;

	# exists() first: naming a scheme that is not one must not add it to the
	# vocabulary, which is what dereferencing the missing entry would do.
	return exists($CATEGORICAL_SCHEMES{$scheme})
		? _scheme_colours_js($scheme)
		: _default_scheme_js();
}

# The name to write into a snippet's SCHEMES['...'] lookup: the one asked for if
# it is a scheme, otherwise the default.  The name is written into a script, and
# it often comes from a request or a saved chart, so only the names in the
# definition above ever reach the page.  An unknown name was always going to draw
# the default colours; this makes sure it can do nothing else.
sub _scheme_name
{
	my $scheme = shift;

	return defined($scheme) && exists($CATEGORICAL_SCHEMES{$scheme})
		? $scheme
		: $DEFAULT_CATEGORICAL_SCHEME;
}

# A chart's id, or undef for one that is not usable, so that the caller's default
# applies.  An id is written into an attribute, a stylesheet selector and a script
# all at once; one of these characters is safe in all three and can be selected
# with "#id".
sub _chart_id
{
	my $id = shift;

	return unless defined($id);
	return $id =~ m{\A[A-Za-z_][A-Za-z0-9_-]*\z} ? $id : undef;
}

# Nothing written into a <script> may end it.  The HTML parser looks for "</script"
# and "<!--" before any JavaScript is read, so quoting cannot help: "<" has to be
# written as an escape, which JavaScript reads back as the same character.  The two
# line separators are newlines to older JavaScript.
sub _script_safe
{
	my $text = shift;

	$text =~ s/</\\u003c/g;
	$text =~ s/\x{2028}/\\u2028/g;
	$text =~ s/\x{2029}/\\u2029/g;
	return $text;
}

# Data as JSON that is safe to write into a <script>.
sub _script_json
{
	return _script_safe($_JSON->encode($_[0]));
}

# Text as the inside of a double-quoted JavaScript string in a <script>.
sub _js_string
{
	my $s = shift;

	$s =~ s/\\/\\\\/g;
	$s =~ s/"/\\"/g;
	$s =~ s/\n/\\n/g;
	$s =~ s/\r/\\r/g;
	return _script_safe($s);
}

# Text as the inside of a JavaScript string of any kind, for a value written into a
# single-quoted string or a template literal, where "$" and the other quotes count.
sub _js_any_string
{
	my $s = _js_string(shift);

	$s =~ s/(['`\$])/\\$1/g;
	return $s;
}

# A colour fit to write into a page, or undef for one that is not, so that the
# caller's default applies.  The characters are those of a CSS colour - a name, a
# hex value, or rgb(), hsl() and the like - and none of them can end a JavaScript
# string, an attribute or a script element.
sub _css_colour
{
	my $colour = shift;

	return unless defined($colour);
	return $colour =~ m{\A[#0-9A-Za-z_ (),.%/-]+\z} ? $colour : undef;
}

# The nonce attribute for each <script> the object writes, with its leading
# space, or nothing.  new() has already checked the characters.
sub _nonce_attr
{
	my $self = shift;

	return defined($self->{nonce}) ? qq{ nonce="$self->{nonce}"} : '';
}

# The chart's title as text for the page.  The object keeps what it was given.
sub _title_html
{
	my $self = shift;

	my $title = $self->{title};
	$title =~ s/&/&amp;/g;
	$title =~ s/</&lt;/g;
	$title =~ s/>/&gt;/g;
	$title =~ s/"/&quot;/g;
	$title =~ s/'/&#39;/g;
	return $title;
}

sub _default_scheme_js
{
	return _scheme_colours_js($DEFAULT_CATEGORICAL_SCHEME);
}

# The table the snippets look a scheme up in, built from the definition above, so
# that a scheme added there is understood by every snippet that offers a scheme
# rather than by the ones somebody remembered to edit.  Each value is the
# scheme's colours as a literal array: the same numbers palette() returns.
sub _schemes_js
{
	my ($self, $declaration) = @_;

	return $declaration . ' SCHEMES = { '
		. join(', ', map { "$_: " . _scheme_colours_js($_) } sort keys %CATEGORICAL_SCHEMES)
		. ' };';
}

sub _preamble
{
	my $html = <<'HTML';
<!DOCTYPE html>
<html lang="en">
HTML
	return $html;
}

sub _head
{
	my $self = shift;

	my $html = <<"HTML";
<head>
	<meta charset="UTF-8">
	<meta name="viewport" content="width=device-width, initial-scale=1.0">
	<title>@{[ $self->_title_html() ]}</title>
	<script@{[ $self->_nonce_attr ]} src="https://d3js.org/d3.v7.min.js"></script>
</head>
HTML
	return $html;
}

sub _svg_attrs
{
	my ($self, $override) = @_;
	my $responsive = defined($override) ? $override : $self->{responsive};
	return $responsive
		? qq{viewBox="0 0 $self->{width} $self->{height}" width="100%"}
		: qq{width="$self->{width}" height="$self->{height}" style="border: 1px solid black;"};
}

# _render_snippet_shell($opts, $container_id, $script)
# Used exclusively by new snippet methods (scatter, table).
# Returns a minimal HTML fragment with a container div and the provided script block.
sub _render_snippet_shell
{
	my ($self, $opts, $container_id, $script) = @_;
	my $w = $self->{width};
	my $h = $self->{height};
	my $svg_attrs = ($opts->{responsive} // $self->{responsive})
		? qq{viewBox="0 0 $w $h" width="100%"}
		: qq{width="$w" height="$h"};
	return <<"SHELL";
<div id="${container_id}_wrap" style="position:relative;">
    <svg id="$container_id" $svg_attrs></svg>
    <div id="${container_id}_tip" style="position:absolute;background:rgba(255,255,255,0.95);border:1px solid #ccc;border-radius:4px;padding:6px 10px;font-size:12px;pointer-events:none;display:none;line-height:1.6;"></div>
</div>
$script
SHELL
}

=head1 SUPPORT

This module is provided as-is without any warranty.

Please report any bugs or feature requests to C<bug-html-d3 at rt.cpan.org>,
or through the web interface at
L<http://rt.cpan.org/NoAuth/ReportBug.html?Queue=HTML-D3>.
I will be notified, and then you'll
automatically be notified of progress on your bug as I make changes.

You can find documentation for this module with the perldoc command.

    perldoc HTML::D3

You can also look for information at:

=head1 BUGS

It would help to have the render routine to return the head and body components separately.

=head1 SEE ALSO

=over 4

=item * L<Configure an Object at Runtime|Object::Configure>

=item * L<Test Dashboard|https://nigelhorne.github.io/HTML-D3/coverage/>

=back

=head1 AUTHOR

Nigel Horne <njh@nigelhorne.com>

=encoding UTF-8

=head1 FORMAL SPECIFICATION

=head2 render_bar_chart

    render_bar_chart : HTML::D3 × (ArrayRef | undef) → Str ∪ ⊥

    pre  data = undef              ⇒ die "Data is not optional"
    pre  ref(data) ≠ 'ARRAY'      ⇒ die "Data must be an array of arrays"
    post result ∈ Str
    post "<!DOCTYPE" ⊆ result
    post ∀ d ∈ data . d[0] ⊆ result

=head2 render_line_chart

    render_line_chart : HTML::D3 × (ArrayRef | undef) → Str ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'  ⇒ die "Data must be an array of arrays"
    post result ∈ Str
    post "<!DOCTYPE" ⊆ result
    post "d3.scalePoint" ⊆ result ∧ "d3.line()" ⊆ result

=head2 render_animated_bar_chart

    render_animated_bar_chart : HTML::D3 × (ArrayRef | undef) → Str ∪ ⊥

    pre  data = undef              ⇒ die "Data is not optional"
    pre  ref(data) ≠ 'ARRAY'      ⇒ die "Data must be an array of arrays"
    post result ∈ Str
    post "<!DOCTYPE" ⊆ result
    post ".transition()" ⊆ result ∧ ".delay(" ⊆ result

=head2 render_animated_line_chart

    render_animated_line_chart : HTML::D3 × (ArrayRef | undef) → Str ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'  ⇒ die "Data must be an array of arrays"
    post result ∈ Str
    post "<!DOCTYPE" ⊆ result
    post "stroke-dashoffset" ⊆ result ∧ "d3.easeLinear" ⊆ result

=head2 render_pie_chart

    render_pie_chart : HTML::D3 × (ArrayRef | undef) × (HashRef | undef) → Str ∪ ⊥

    pre  data = undef              ⇒ die "Data is not optional"
    pre  ref(data) ≠ 'ARRAY'      ⇒ die "Data must be an array of arrays"
    post result ∈ Str
    post "<!DOCTYPE" ⊆ result
    post "d3.pie()" ⊆ result ∧ "d3.arc()" ⊆ result ∧ "'#1f77b4'" ⊆ result
                                      -- category10's colours, inlined: no d3.scheme* is read
    post opts.separator = S        ⇒  " S " ⊆ result (SVG legend: label S value)

=head2 render_animated_pie_chart

    render_animated_pie_chart : HTML::D3 × (ArrayRef | undef) × (HashRef | undef) → Str ∪ ⊥

    pre  data = undef              ⇒ die "Data is not optional"
    pre  ref(data) ≠ 'ARRAY'      ⇒ die "Data must be an array of arrays"
    post result ∈ Str
    post "<!DOCTYPE" ⊆ result
    post "attrTween" ⊆ result ∧ "d3.interpolate" ⊆ result
    post opts.separator = S        ⇒  " S " ⊆ result (SVG legend: label S value)

=head2 render_line_chart_snippet

    render_line_chart_snippet :
        HTML::D3 × (ArrayRef | undef) × (HashRef | undef) → HashRef ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'  ⇒ die "Data must be an array of arrays"
    post result ∈ HashRef
    post result.svg_id = opts.id // "chart"
    post result.html ∈ Str
    post "<!DOCTYPE" ∉ result.html

=head2 render_zoomable_line_chart_snippet

    render_zoomable_line_chart_snippet :
        HTML::D3 × (ArrayRef | undef) × (HashRef | undef) → HashRef ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'  ⇒ die "Data must be an array of arrays"
    post result ∈ HashRef
    post result.svg_id = opts.id // "chart"
    post result.html ∈ Str
    post "<!DOCTYPE" ∉ result.html
    post "d3.brushX()" ⊆ result.html
    post opts.animated = 1  ⇒  "stroke-dashoffset" ⊆ result.html
                              ∧ "initialDrawDone" ⊆ result.html

=head2 render_pie_chart_snippet

    render_pie_chart_snippet :
        HTML::D3 × (ArrayRef | undef) × (HashRef | undef) → HashRef ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'  ⇒ die "Data must be an array of arrays"
    pre  ∀ d ∈ data . d[1] < 0  ⇒  d[1] := |d[1]|      -- negative → absolute
    pre  ∀ d ∈ data . d[1] = 0  ⇒  d ∉ result           -- zero → omitted
    post result ∈ HashRef
    post result.svg_id = "pie_chart"
    post result.html ∈ Str
    post "<!DOCTYPE" ∉ result.html
    post "d3.pie()" ⊆ result.html ∧ "schemeTableau10" ⊆ result.html
    post opts.color_scheme = S ∧ S ∈ categorical_schemes()
                            ⇒ the D3 expression of S ⊆ result.html
    post opts.color_scheme ∉ categorical_schemes()
                            ⇒ "schemeTableau10" ⊆ result.html  -- the default scheme
    post opts.animated = 1  ⇒  "attrTween" ⊆ result.html
                              ∧ "initialDrawDone" ⊆ result.html
    post opts.donut = 1     ⇒  "innerRadius" ⊆ result.html
    post opts.max_slices = N ∧ N ≥ 2 ∧ |data| > N
                            ⇒  |result_slices| = N ∧ "Other" ∈ result_labels
    post opts.separator = S ⇒  " S " ⊆ result.html (HTML legend: label S value (pct%))

=head2 render_heatmap_snippet

    render_heatmap_snippet :
        HTML::D3 × (ArrayRef | undef) × (HashRef | undef) → HashRef ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'       ⇒ die "Data must be an array of arrays"
    pre  ∃ pt ∈ data . ref(pt) ≠ 'ARRAY'
                                   ⇒ die "Each data point must be an array reference"
    pre  ∃ pt ∈ data . |pt| < 3   ⇒ die "Each data point must have at least 3 elements"
    pre  ∃ pt ∈ data . defined(pt[2]) ∧ ¬numeric(pt[2])
                                   ⇒ die "Value must be numeric"
    pre  opts.color_scheme = S ∧ S ∉ {YlOrRd,Blues,Greens,Purples,RdPu,YlGnBu}
                                   ⇒ die "Unknown color_scheme: S"
    pre  opts.cell_padding = N ∧ (N < 0 ∨ N > 8)
                                   ⇒ die "cell_padding must be between 0 and 8"
    pre  ∀ pt ∈ data . pt[2] = undef ⇒ pt ∉ result     -- undef rows skipped
    pre  ∃ pt₁,pt₂ ∈ data . pt₁[0]=pt₂[0] ∧ pt₁[1]=pt₂[1]
                                   ⇒ last-write wins
    post result ∈ HashRef
    post result.svg_id = "heatmap"
    post result.html ∈ Str
    post "<!DOCTYPE" ∉ result.html
    post "scaleSequential" ⊆ result.html
    post opts.animated = 1         ⇒ "prefers-reduced-motion" ⊆ result.html
    post opts.legend = 1           ⇒ "linearGradient" ⊆ result.html

=head2 render_bar_chart_snippet

    render_bar_chart_snippet :
        HTML::D3 × (ArrayRef | undef) × (HashRef | undef) → HashRef ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'       ⇒ die "Data must be an array of arrays"
    pre  ∃ pt ∈ data . ref(pt) ≠ 'ARRAY'
                                   ⇒ die "Each data point must be an array reference"
    pre  ∃ pt ∈ data . |pt| < 2   ⇒ die "Each data point must have at least 2 elements"
    pre  ∃ pt ∈ data . defined(pt[1]) ∧ ¬numeric(pt[1])
                                   ⇒ die "Value must be numeric"
    pre  opts.orientation ∉ {'vertical','horizontal'}
                                   ⇒ die "orientation must be 'vertical' or 'horizontal'"
    pre  opts.sort_bars ∉ {'value','label','none'}
                                   ⇒ die "sort_bars must be 'value', 'label', or 'none'"
    pre  ∀ pt ∈ data . pt[1] < 0  ⇒  pt[1] := |pt[1]|      -- negative → absolute
    pre  ∀ pt ∈ data . pt[1] = undef ⇒ pt ∉ result          -- undef rows skipped
    post result ∈ HashRef
    post result.svg_id = opts.id // "bar_chart"
    post result.html ∈ Str
    post "<!DOCTYPE" ∉ result.html
    post "d3.scaleBand" ⊆ result.html ∧ "d3.scaleLinear" ⊆ result.html
    post opts.animated = 1         ⇒ "prefers-reduced-motion" ⊆ result.html
    post opts.color = 'categorical' ⇒ the default scheme's expression
                                      ("schemeTableau10") ⊆ result.html
    post opts.max_bars = N ∧ N ≥ 2 ∧ |data| > N
                            ⇒ |result_bars| = N ∧ "Other" ∈ result_labels

=head2 render_multi_series_line_chart_snippet

    render_multi_series_line_chart_snippet :
        HTML::D3 × (ArrayRef | undef) × (HashRef | undef) → HashRef ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'        ⇒ die "Data must be an array of series"
    pre  ∃ s ∈ data . ref(s) ≠ 'HASH'
                                    ⇒ die "Each series must be a hashref with name and data"
    pre  ∃ s ∈ data . ¬defined(s.name) ∨ ref(s.data) ≠ 'ARRAY'
    pre  opts.x_order ∉ {undef, 'auto', 'data', 'sort'}
                                    ⇒ die "Unknown x_order: <x_order>"
                                    ⇒ die "Each series must be a hashref with name and data"
    post result ∈ HashRef
    post result.svg_id = opts.id // "chart"
    post L = the labels of every series, first-seen order, as strings
    post opts.x_order ≠ 'data' ∧ ∀ l ∈ L . numeric(l)
                                    ⇒ the X domain is L sorted numerically
    post opts.colours holds a CSS colour
                                    ⇒ series i is drawn in the (i mod n)th of those colours,
                                      whatever opts.scheme is
    post opts.x_order = 'auto' ∧ ∀ l ∈ L . iso_date(l)
                                    ⇒ the X domain is L sorted as strings
    post opts.x_order = 'sort' ∧ ∃ l ∈ L . ¬numeric(l)
                                    ⇒ the X domain is L sorted as strings
    post otherwise                  ⇒ the X domain is L
    post the X domain is sorted     ⇒ each series' points are in domain order
    post result.html ∈ Str
    post "<!DOCTYPE" ∉ result.html
    post "d3.scalePoint" ⊆ result.html ∧ "d3.scaleLinear" ⊆ result.html
    post "d3.line()" ⊆ result.html
    post #{path ∈ result.html : class = "msl-line"} = |data|   -- one path per series
    post opts.x_label ≠ ''          ⇒ "msl-axis-label" ⊆ result.html
    post opts.y_label ≠ ''          ⇒ "msl-axis-label" ⊆ result.html
    post opts.scheme = S ∧ S ∈ categorical_schemes()
                                    ⇒ the colours of S, as a JS array, ⊆ result.html
    post opts.scheme ∉ categorical_schemes()
                                    ⇒ the default scheme's colours ⊆ result.html
                                      -- not a d3.scheme<S> expression
    post opts.animated = 1          ⇒ "stroke-dashoffset" ⊆ result.html
                                      ∧ "prefers-reduced-motion" ⊆ result.html

=head2 render_scatter_chart_snippet

    render_scatter_chart_snippet :
        HTML::D3 × (ArrayRef | undef) × (HashRef | undef) → HashRef ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'       ⇒ die "Data must be an array of arrays"
    pre  ∃ pt ∈ data . ref(pt) ≠ 'ARRAY'
                                   ⇒ die "Each data point must be an array reference"
    pre  ∃ pt ∈ data . |pt| < 2   ⇒ die "Each data point must have at least 2 elements"
    pre  ∃ pt ∈ data . ¬numeric(pt[0])
                                   ⇒ die "X value must be numeric"
    pre  ∃ pt ∈ data . ¬numeric(pt[1])
                                   ⇒ die "Y value must be numeric"
    post result ∈ HashRef
    post result.svg_id = opts.id // "scatter_chart"
    post result.html ∈ Str
    post "<!DOCTYPE" ∉ result.html
    post "d3.scaleLinear" ⊆ result.html
    post opts.animated = 1         ⇒ "prefers-reduced-motion" ⊆ result.html
    post opts.colour_by_series = 1 ∧ ∃ pt ∈ data . defined(pt[3].series)
                                   ⇒ "scaleOrdinal" ⊆ result.html
                                     ∧ "seriesNames" ⊆ result.html
                                     ∧ legend drawn (margin right = 140)
    post opts.colour_by_series = 1 ∧ opts.scheme = S ∧ S ∈ categorical_schemes()
                                   ⇒ the D3 expression of S ⊆ result.html
    post opts.colour_by_series = 1 ∧ opts.scheme ∉ categorical_schemes()
                                   ⇒ the default scheme's expression ⊆ result.html
    post ∃ pt ∈ data . defined(pt[3].size)
                                   ⇒ "d3.scaleSqrt" ⊆ result.html ∧ "rScale" ⊆ result.html
    post opts.radius_range = [A,B]
                                   ⇒ "range([A,B])" ⊆ result.html
    post ∀ pt ∈ data . pt[3].size = undef
                                   ⇒ "rScale" ∉ result.html      -- fixed radius

=head2 render_table_snippet

    render_table_snippet :
        HTML::D3 × (ArrayRef | undef) × (HashRef | undef) → HashRef ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'       ⇒ die "Data must be an array of arrays"
    pre  |data| = 0                ⇒ die "Data must have at least one row (header row)"
    pre  ∃ row ∈ data . ref(row) ≠ 'ARRAY'
                                   ⇒ die "Each row must be an array reference"
    post result ∈ HashRef
    post result.table_id = opts.id // "data_table"
    post result.html ∈ Str
    post "<!DOCTYPE" ∉ result.html
    post opts.sortable ≠ 0         ⇒ "dt-sortable" ⊆ result.html

=head2 render_stacked_bar_snippet

    render_stacked_bar_snippet :
        HTML::D3 × (ArrayRef | undef) × (HashRef | undef) → HashRef ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'        ⇒ die "Data must be an array of hashes"
    pre  ∃ row ∈ data . ref(row) ≠ 'HASH'
                                    ⇒ die "Each data point must be a hash reference"
    pre  ∃ row ∈ data . ¬numeric(row[val_col])
                                    ⇒ die "Value must be numeric"
    pre  opts.orient ∉ {'v','h'}    ⇒ die "orient must be 'v' or 'h'"
    pre  defined(opts.sort) ∧ opts.sort ∉ {'value','label'}
                                    ⇒ die "sort must be 'value' or 'label'"
    post result ∈ HashRef
    post result.svg_id = opts.id // "stacked_bar"
    post result.html ∈ Str
    post "<!DOCTYPE" ∉ result.html
    post "d3.stack()" ⊆ result.html
    post "SCHEMES" ⊆ result.html
    post opts.scheme = S ∧ S ∈ categorical_schemes()
                                    ⇒ the D3 expression of S ⊆ result.html
    post opts.scheme ∉ categorical_schemes()
                                    ⇒ the default scheme's expression ⊆ result.html

=head2 render_combo_snippet

    render_combo_snippet :
        HTML::D3 × (ArrayRef | undef) × (HashRef | undef) → HashRef ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'        ⇒ die "Data must be an array of hashes"
    pre  ∃ row ∈ data . ref(row) ≠ 'HASH'
                                    ⇒ die "Each data point must be a hash reference"
    pre  ∃ row ∈ data . ¬numeric(row[bar_col])
                                    ⇒ die "Bar value must be numeric"
    pre  ∃ row ∈ data . ¬numeric(row[line_col])
                                    ⇒ die "Line value must be numeric"
    post result ∈ HashRef
    post result.svg_id = opts.id // "combo_chart"
    post result.html ∈ Str
    post "<!DOCTYPE" ∉ result.html
    post "d3.scaleBand" ⊆ result.html ∧ "d3.scaleLinear" ⊆ result.html
    post "axisRight" ⊆ result.html
    post opts.bar_color = undef ∧ opts.scheme = S ∧ S ∈ categorical_schemes()
                                    ⇒ colour_at(S, 0) is the bar fill
    post opts.line_color = undef ∧ opts.scheme = S ∧ S ∈ categorical_schemes()
                                    ⇒ colour_at(S, 1) is the line stroke
    post "</b>" ∉ result.html ∧ "<\/b>" ∈ result.html

=head2 render_treemap_snippet

    render_treemap_snippet :
        HTML::D3 × (ArrayRef | HashRef | undef) × (HashRef | undef) → HashRef ∪ ⊥

    pre  ref(data) ∉ {'ARRAY','HASH'}
                                    ⇒ die "Data must be an array of hashes or a hash tree"
    pre  ref(data) = 'ARRAY' ∧ ∃ row ∈ data . ref(row) ≠ 'HASH'
                                    ⇒ die "Each flat row must be a hash reference"
    pre  ref(data) = 'ARRAY' ∧ ∃ row ∈ data . ¬exists(row.path)
                                    ⇒ die "Each flat row must have a 'path' key"
    pre  ref(data) = 'ARRAY' ∧ ∃ row ∈ data . ¬numeric(row.value)
                                    ⇒ die "Each flat row must have a numeric 'value' key"
    pre  ref(data) = 'ARRAY' ∧ ∃ row ∈ data . defined(row.color_value) ∧ ¬finite(row.color_value)
                                    ⇒ die "Each flat row's 'color_value' must be numeric"
    pre  ref(data) = 'HASH' ∧ ∃ node ∈ tree . defined(node.color_value) ∧ ¬finite(node.color_value)
                                    ⇒ die "Each node's 'color_value' must be numeric"
    pre  BV ∧ opts.color_scheme ∉ sequential schemes
                                    ⇒ die "Unknown color_scheme: <color_scheme>"
        where BV ≡ ∃ tile . defined(tile.color_value)
    post result ∈ HashRef
    post result.svg_id = opts.id // "treemap"
    post result.html ∈ Str
    post "<!DOCTYPE" ∉ result.html
    post "d3.treemap()" ⊆ result.html
    post ref(data) = 'ARRAY' ⇒ "d3.stratify()" ⊆ result.html
    post ref(data) = 'HASH'  ⇒ "d3.hierarchy(" ⊆ result.html
    post opts.scheme = S ∧ S ∈ categorical_schemes()
                                    ⇒ the D3 expression of S ⊆ result.html
    post BV                         ⇒ "d3.scaleSequential(" ⊆ result.html ∧ "tm-legend" ⊆ result.html
    post ¬BV                        ⇒ "scaleSequential" ∉ result.html
    post opts.scheme ∉ categorical_schemes()
                                    ⇒ the default scheme's expression ⊆ result.html

=head2 render_histogram_snippet

    render_histogram_snippet :
        HTML::D3 × (ArrayRef | undef) × (HashRef | undef) → HashRef ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'        ⇒ die "Data must be an array of numeric values"
    pre  ∃ v ∈ data . ¬numeric(v)  ⇒ die "Each value must be numeric"
    pre  defined(opts.bins) ∧ (¬integer(opts.bins) ∨ opts.bins < 1)
                                    ⇒ die "bins must be a positive integer"
    pre  opts.binned = 1 ∧ |data| = 0
                                    ⇒ die "Data must contain at least one bin"
    pre  opts.binned = 1 ∧ ∃ b ∈ data . ref(b) ≠ 'HASH'
                                    ⇒ die "Each pre-binned entry must be a hash reference"
    pre  opts.binned = 1 ∧ ∃ b ∈ data . ¬numeric(b.count)
                                    ⇒ die "Bin count must be numeric"
    pre  opts.binned = 1 ∧ ∃ b ∈ data . b.count < 0
                                    ⇒ die "Bin count must not be negative"
    pre  opts.binned = 1 ∧ ∃ b ∈ data . ¬defined(b.label) ∧ ¬(numeric(b.lo) ∧ numeric(b.hi))
                                    ⇒ die "Each pre-binned entry must have a label or numeric lo and hi"
    pre  opts.binned = 1 ∧ ¬defined(b.label) ∧ numeric(b.lo) ∧ numeric(b.hi)
                                    ⇒ b.label := "[lo,hi)"
    post result ∈ HashRef
    post result.svg_id = opts.id // "histogram"
    post result.html ∈ Str
    post "<!DOCTYPE" ∉ result.html
    post opts.binned ≠ 1            ⇒ "d3.bin()" ⊆ result.html
    post opts.binned = 1            ⇒ "d3.bin()" ∉ result.html ∧ "scaleBand" ⊆ result.html
    post opts.color defined         ⇒ c(clone)      -- explicit colour is the bar fill
    post opts.color = undef ∧ opts.scheme = S ∧ S ∈ categorical_schemes()
                                    ⇒ the D3 expression of S subscripted "[0]"
                                      ⊆ result.html            -- colour_at(S, 0)
    post opts.color = undef ∧ opts.scheme ∉ categorical_schemes()
                                    ⇒ the default scheme's first colour ⊆ result.html
    post opts.bins = undef          ⇒ "Math.log2" ⊆ result.html
    post opts.x_label ≠ ''         ⇒ "hg-axis-label" ⊆ result.html

=head2 render_line_chart_with_tooltips

    render_line_chart_with_tooltips : HTML::D3 × (ArrayRef | undef) → Str ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'  ⇒ die "Data must be an array of arrays"
    post result ∈ Str
    post "<!DOCTYPE" ⊆ result
    post "mouseover" ⊆ result
    post "</b>" ∉ result ∧ "<\/b>" ∈ result

=head2 render_multi_series_line_chart_with_tooltips

    render_multi_series_line_chart_with_tooltips : HTML::D3 × (ArrayRef | undef) → Str ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'  ⇒ die "Data must be an array of hashes"
    post result ∈ Str
    post "<!DOCTYPE" ⊆ result
    post "</b>" ∉ result ∧ "<\/b>" ∈ result

=head2 render_multi_series_line_chart_with_animated_tooltips

    render_multi_series_line_chart_with_animated_tooltips : HTML::D3 × (ArrayRef | undef) → Str ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'   ⇒ die "Data must be an array of hashes"
    post result ∈ Str
    post "<!DOCTYPE" ⊆ result
    post "translateY" ⊆ result
    post "</b>" ∉ result ∧ "<\/b>" ∈ result

=head2 render_multi_series_line_chart_with_legends

    render_multi_series_line_chart_with_legends : HTML::D3 × (ArrayRef | undef) → Str ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'  ⇒ die "Data must be an array of hashes"
    post result ∈ Str
    post "<!DOCTYPE" ⊆ result
    post ".legend" ⊆ result

=head2 render_multi_series_line_chart_with_interactive_legends

    render_multi_series_line_chart_with_interactive_legends : HTML::D3 × (ArrayRef | undef) → Str ∪ ⊥

    pre  ref(data) ≠ 'ARRAY'            ⇒ die "Data must be an array of hashes"
    post result ∈ Str
    post "<!DOCTYPE" ⊆ result
    post "isVisible" ⊆ result
    post "isVisible ? 0 : 1" ⊆ result
    post ".legend" ⊆ result

=head1 LICENSE AND COPYRIGHT

Copyright 2025-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut

1;
