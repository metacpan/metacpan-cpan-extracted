package Web::VWF::Display::table;

use strict;
use warnings;

use version; our $VERSION = version->declare('0.005.1');

use CGI::Info;
use Config::Auto;
use File::Spec;
use Text::xSV::Slurp;
use File::Slurp;	# For read_file

# Read in a small flat file of ! delimted records and make them available
# as object methods so that they can be read from a page display routine or
# template

# An optional filename can be given, if it isn't then it's derived from the
# class name, which works most of the time.  A page already has the site's
# configuration and passes it in; it is only read from disc when none is given.
sub new {
	my $proto = shift;
	my %args = (ref($_[0]) eq 'HASH') ? %{$_[0]} : @_;

	my $class = ref($proto) || $proto;
	my $info = $args{info} || CGI::Info->new();
	my $config = $args{config};

	unless($config) {
		my $path;

		if($ENV{'DOCUMENT_ROOT'}) {
			$path = File::Spec->catdir(
				$ENV{'DOCUMENT_ROOT'},
				File::Spec->updir(),
				'lib',
				'conf'
			);
		} else {
			$path = File::Spec->catdir(
				$ENV{'HOME'},
				'lib',
				'conf'
			);
		}
		eval {
			$config = Config::Auto::parse($info->domain_name(), path => $path);
		};
		if($@) {
			die "Configuration error: $@: $path/", $info->domain_name();
		}
	}
	return bless {
		_config => $config,
		_info => $info,
		_table => $args{table},
	}, $class;
}

sub get_file_path {
	my $self = shift;

	my $dir = $self->{_config}->{root_dir} || $self->{_info}->root_dir();
	$dir .= '/databases';

	my $filename;

	if($self->{_table}) {
		$filename = $self->{_table};
	} else {
		$filename = ref($self);
	}
	$filename =~ s/::/\//g;

	# The table name becomes part of a path, so it must stay inside databases/
	die "Invalid table name '$filename'" if(($filename =~ m{(?:\A|/)\.\.(?:/|\z)}) || ($filename =~ m{\A/}));

	my $rc = "$dir/$filename";
	if((!-f $rc) || (!-r $rc)) {
		die "Can't open $rc";
	}
	return $rc;
}

sub columns {
	my $self = shift;

	return $self->load_data()->{'_columns'};
}

sub fetch {
	my $self = shift;
	my %args = (ref($_[0]) eq 'HASH') ? %{$_[0]} : @_;

	$self->load_data();

	my $key = $args{key};
	# "0" is a key like any other
	unless(defined($key) && length($key)) {
		# Return all the data as an array of hashes
		return $self->{_data_as_array};
	}
	# Return just one hash
	return $self->{_data_as_hash}->{$key};
}

sub fetch_as_hash {
	my $self = shift;

	return $self->load_data()->{'_data_as_hash'};
}

sub load_data {
	my $self = shift;

	if($self->{_data_as_array} && $self->{_data_as_hash}) {
		return $self;
	}
	my $filename = $self->get_file_path();
	unless(-r $filename) {
		die "$filename: $!";
	}
	# Slurp it all in, it won't be that big
	# Remove comments and empty lines
	my $in = join('', grep({ !/^\s*(#|$)/ } read_file($filename)));

	my $data = xsv_slurp(
		shape => 'aoh',
		text_csv => {
			sep_char => '!',
			allow_loose_quotes => 1,
			blank_is_undef => 1,
			empty_is_undef => 1,
		},
		string => \$in
	);
	$self->{_data_as_array} = $data;

	# Create list of columns
	my $first = $self->{_data_as_array}[0];

	my @column_names = keys(%{$first});
	$self->{_columns} = \@column_names;

	$self->{_data_as_hash} = xsv_slurp(
		shape => 'hoh',
		# The rows are keyed on a column called key, not on the first column
		# (RT79478).
		# key => $column_names[0],
		key => 'key',
		text_csv => {
			sep_char => '!',
			allow_loose_quotes => 1,
			blank_is_undef => 1,
			empty_is_undef => 1,
		},
		string => \$in
	);

	return $self;
}

# sub AUTOLOAD {
	# my $self = shift;
	# my $type = ref($self) or die "$self is not an object";
# 
	# my $name = $AUTOLOAD;
	# $name =~ s/.*://;   # strip fully-qualified portion
# 
	# if($name eq 'DESTROY') {
		# return;
	# }
# 
	# $self->load_data();
# 
# warn $name;
# 
	# # unless (exists $self->{_permitted}->{$name} ) {
		# # croak "Can't access `$name' field in class $type";
	# # }
# 
	# # if (@_) {
		# # return $self->{$name} = shift;
	# # } else {
		# # return $self->{$name};
	# # }
# }

1;

=encoding utf8

=head1 NAME

Web::VWF::Display::table - Read a small flat file for a page or its template

=head1 VERSION

Version 0.005.1

=head1 SYNOPSIS

	# databases/planets.txt, with a column called key:
	#	key!name
	#	1!Mercury
	my $table = Web::VWF::Display::table->new(
		config => $self->{config},
		info => $self->{_info},
		table => 'planets.txt',
	);
	my $rows = $table->fetch();	# [ { key => '1', name => 'Mercury' } ]
	my $row = $table->fetch(key => '1');

=head1 DESCRIPTION

B<This is not a page> and so it is not in the C<display> setting: it does not
inherit from L<Web::VWF::Display>.  It is a helper for a page or template that
wants a small C<!>-separated file with a header line, read from
F<databases/NAME> in the site's C<root_dir>.  Blank lines and lines starting
with C<#> are ignored.  One of the columns must be called C<key>.  The
C<root_dir> comes from the configuration passed to L</new>; without one, the
settings are found with L<Config::Auto> in F<$DOCUMENT_ROOT/../lib/conf>, or
F<$HOME/lib/conf>.  The example site's C<planets> page uses this module.

=head1 METHODS

=head2 new

Takes C<config> (the site's configuration, read from disc if not given), C<info>
(a L<CGI::Info>, made if not given) and C<table>, the file's name, which is the
class name, with C</> for C<::>, if not given.  Dies when the configuration has
to be read and cannot be.

=head3 API SPECIFICATION

=head4 INPUT

	{
		config => { type => 'hashref', optional => 1 },
		info => { type => 'object', optional => 1 },
		table => { type => 'string', optional => 1 },
	}

=head4 OUTPUT

	{ type => 'object', isa => 'Web::VWF::Display::table' }

=head2 get_file_path

The path of the file, which must be readable and inside F<databases/>.  Dies
otherwise.

=head2 columns

The names of the columns, as an array reference, in no particular order.

=head2 fetch

With C<key>, the row with that value in the C<key> column as a hash reference;
without, all the rows, in the order of the file, as an array reference of hash
references.

=head2 fetch_as_hash

All the rows as a hash reference keyed on the C<key> column.

=head2 load_data

Reads the file once.  The other methods call it.

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2010-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut
