package Monitoring::Sneck::DangerNoodle::App::Command::evidence;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English      qw(-no_match_vars);
use MIME::Base64 qw(decode_base64);
use File::Slurp  qw(read_file write_file);
use File::Spec;
use Digest::SHA                              qw(sha256_hex);
use Crypt::JSON::Sign;
use Monitoring::Sneck::DangerNoodle::Signing ();
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::evidence - signed evidence of what DangerNoodle knows of instances

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle evidence create [<instance filter>] [--section <section>] [--type <type>] [--since <age|time>]
        [--split instance|group] [-F json|markdown|text] [-o <file|dir>] [--sign [--key <key>|--key-path <file>]]
    dangernoodle evidence list [--since <age|time>] [--by <user>]
    dangernoodle evidence show <id>
    dangernoodle evidence get <id> [-o <file|dir>]
    dangernoodle evidence sign <id> [--key <key>|--key-path <file>]
    dangernoodle evidence verify <file> [--signature <file>]

=head1 DESCRIPTION

Makes one document of what DangerNoodle knows of a set of instances,
for handing to a auditor. Its SHA-256 goes in the audit log, the server
keeps a copy, and it may be signed with a SSH key, so it can later be
shown to be what DangerNoodle said then. See C<docs/evidence.md>.

- create :: Makes a document, or with --split one per instance or
primary group, and writes it to -o, a file, or a directory with
--split, named as the server says, such as C<evidence-12.json>. Without
-o, a single document goes to standard output. The hash of each is
printed to standard error. --sign signs each and writes the signature
next to it as C<.sig>.

- list :: The documents kept, newest first.

- show :: What is known of one, its hash, instances, and signatures.

- get :: Writes the copy kept, and its signatures, to -o, or to
standard output without one.

- sign :: Signs a kept document, adding the signature to it.

- verify :: Checks a file is a document the server made, by its hash,
and checks its signatures, C<FILE.sig> if there and --signature not
given.

The sections are instance, inventory, drift, vulns, compliance,
waivers, jobs, and trust, all by default. --type limits inventory to
those types, which may be area sections. --since is how far back jobs
go, as a age such as 30d or a time, default 30 days. -F is the format,
default json. The hash and signatures are of the exact bytes of that
format.

Creating needs the evidence permission, and grants seeing everything
in the document. See C<docs/acl-permissions.md>.

=head1 EXAMPLES

    dangernoodle evidence create -g web -F markdown -o web.md --sign
    dangernoodle evidence create --split group -o ./evidence --section vulns,compliance,jobs
    dangernoodle evidence list --since 90d
    dangernoodle evidence verify web.md

=cut

sub abstract { return 'signed evidence of what DangerNoodle knows of instances' }

sub usage_desc { return '%c evidence <create|list|show|get|sign|verify> %o' }

sub opt_spec {
	my ($class) = @_;

	return (
		[ 'section=s@',   'sections, for create' ],
		[ 'type|t=s@',    'inventory types, for create' ],
		[ 'since=s',      'how far back, as a age such as 30d or a time, for create and list' ],
		[ 'split=s',      'one document per instance or group, for create' ],
		[ 'format|F=s',   'json, markdown, or text, for create, default json' ],
		[ 'output|o=s',   'file, or directory with --split, to write to, for create and get' ],
		[ 'sign',         'sign each document made, for create' ],
		[ 'key=s',        'fingerprint or comment of the key in ssh-agent to sign with, for create and sign' ],
		[ 'key-path=s',   'key file to sign with instead of ssh-agent, for create and sign' ],
		[ 'by=s@',        'patterns for who made it, for list' ],
		[ 'signature=s@', 'signature files, for verify' ],
		$class->filter_opt_spec,
	);
} ## end sub opt_spec

sub actions {
	return {
		create => 'action_create',
		list   => 'action_list',
		show   => 'action_show',
		get    => 'action_get',
		sign   => 'action_sign',
		verify => 'action_verify',
	};
} ## end sub actions

sub option_actions {
	my ($self) = @_;

	my %option_actions = (
		section     => ['create'],
		type        => ['create'],
		since       => [ 'create', 'list' ],
		split       => ['create'],
		format      => ['create'],
		output      => [ 'create', 'get' ],
		sign        => ['create'],
		key         => [ 'create', 'sign' ],
		'key-path'  => [ 'create', 'sign' ],
		by          => ['list'],
		'signature' => ['verify'],
	);
	$option_actions{$_} = ['create'] foreach ( $self->filter_options );

	return \%option_actions;
} ## end sub option_actions

# See option_values in Monitoring::Sneck::DangerNoodle::App::Command. These
# are @SECTIONS and @FORMATS of Monitoring::Sneck::DangerNoodle::Evidence.
sub option_values {
	return {
		section => [qw(instance inventory drift vulns compliance waivers jobs trust)],
		split   => [qw(instance group)],
		format  => [qw(json markdown text)],
	};
}

# See option_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_names {
	my ($self) = @_;

	return { %{ $self->SUPER::option_names }, type => 'inventory-type' };
}

sub action_create {
	my ( $self, $opt ) = @_;

	my %args = %{ $self->instance_filter($opt) };
	$args{sections} = $self->split_list( $opt->{section} )  if defined( $opt->{section} );
	$args{types}    = $self->split_list( $opt->{type} )     if defined( $opt->{type} );
	$args{since}    = $self->time_from_age( $opt->{since} ) if defined( $opt->{since} );
	$args{split}    = $opt->{split}                         if defined( $opt->{split} );
	$args{format}   = $opt->{format}                        if defined( $opt->{format} );
	if ( defined( $opt->{split} ) && !defined( $opt->{output} ) ) {
		die("--split makes several documents, give -o a directory to write them to\n");
	}
	if ( $opt->{sign} && !defined( $opt->{output} ) ) {
		die("--sign writes the signature next to the document, give -o\n");
	}
	my $signing_key;
	$signing_key = $self->signing_key($opt) if $opt->{sign};

	my $result = $self->call( 'evidence.create', \%args );
	if ( $self->json_mode && !defined( $opt->{output} ) ) {
		$self->print_json($result);
		return;
	}
	foreach my $document ( @{ $result->{documents} } ) {
		my $bytes = decode_base64( $document->{content} );
		my $path  = $self->_write_document( $opt->{output}, defined( $opt->{split} ), $document->{file_name}, $bytes );
		print STDERR 'evidence '
			. $document->{id}
			. ( defined( $document->{label} ) ? ' (' . $document->{label} . ')' : '' )
			. ' sha256 '
			. $document->{sha256}
			. ( defined($path) ? ' ' . $path : '' ) . "\n";
		next if !$opt->{sign};
		my $signed = eval { $self->_sign_document( $signing_key, $document->{id}, $bytes, $path ); 1 };
		die( 'evidence ' . $document->{id} . ' was made, but signing it failed: ' . $EVAL_ERROR ) if !$signed;
	} ## end foreach my $document ( @{ $result->{documents} ...})

	return;
} ## end sub action_create

# _write_document
#
# Writes a document's bytes where -o says, or to standard output.
#
# Args...
#   - output :: The -o value, or undef for standard output.
#   - is_dir :: If true, output is a directory, made if missing, the
#     file going in it under file_name.
#   - file_name :: The name the server gave it, such as evidence-12.json.
#   - bytes :: The document's bytes.
#
# Returns the path written, or undef for standard output. Dies if
# writing fails.
#
# Example...
#   $self->_write_document( './evidence', 1, 'evidence-12-web.md', $bytes );    # './evidence/evidence-12-web.md'
sub _write_document {
	my ( $self, $output, $is_dir, $file_name, $bytes ) = @_;

	if ( !defined($output) ) {
		binmode( STDOUT, ':raw' );
		print $bytes;
		return undef;
	}
	my $path = $output;
	if ( $is_dir || -d $output ) {
		if ( !-d $output ) {
			mkdir($output) or die( 'could not make the directory "' . $output . '": ' . $OS_ERROR . "\n" );
		}
		$path = File::Spec->catfile( $output, $file_name );
	}
	write_file( $path, { binmode => ':raw', err_mode => 'quiet' }, $bytes )
		or die( 'could not write "' . $path . '": ' . $OS_ERROR . "\n" );

	return $path;
} ## end sub _write_document

# _sign_document
#
# Signs a document's bytes, sends the signature via evidence.sign, and
# writes it next to the document as PATH.sig.
#
# Args...
#   - signing_key :: The key, as from signing_key in
#     Monitoring::Sneck::DangerNoodle::App::Command.
#   - id :: The evidence ID.
#   - bytes :: The document's bytes.
#   - path :: Where the document was written, or undef to not write the
#     signature anywhere.
#
# Returns nothing. Dies if signing or sending it fails.
#
# Example...
#   $self->_sign_document( $key, 12, $bytes, 'web.md' );    # writes web.md.sig
sub _sign_document {
	my ( $self, $signing_key, $id, $bytes, $path ) = @_;

	my $signer = Crypt::JSON::Sign->new( namespace => $Monitoring::Sneck::DangerNoodle::Signing::EVIDENCE_NAMESPACE );
	my $signature = $signer->sign_string( $bytes, $signing_key );
	my $result = $self->call( 'evidence.sign', { id => $id, signature => $signature } );
	if ( defined($path) ) {
		write_file( $path . '.sig', { binmode => ':raw', err_mode => 'quiet' }, $signature )
			or die( 'could not write "' . $path . '.sig": ' . $OS_ERROR . "\n" );
	}
	print STDERR 'evidence ' . $id . ' signed with ' . ( $result->{evidence}[0]{fingerprint} // 'unknown' ) . "\n";

	return;
} ## end sub _sign_document

sub action_list {
	my ( $self, $opt ) = @_;

	my %args;
	$args{since}      = $self->time_from_age( $opt->{since} ) if defined( $opt->{since} );
	$args{created_by} = $self->split_list( $opt->{by} )       if defined( $opt->{by} );
	my $result = $self->call( 'evidence.list', \%args );
	$self->print_table(
		columns => [qw(id ctime created_by format label instances sections signatures sha256)],
		rows    => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_show {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'evidence.show', { id => $self->need_arg( $id, 'evidence ID' ) } );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}
	my %row     = %{ $result->{row} };
	my $signing = delete( $row{signing} );
	$self->print_row(
		row   => \%row,
		order =>
			[qw(id ctime created_by format label file_name sha256 size since sections filter instances signatures)],
	);
	return if !defined( $signing->[0] );
	print "\n";
	$self->print_table( columns => [qw(signed_by fingerprint user key_status time)], rows => $signing );

	return;
} ## end sub action_show

sub action_get {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'evidence.get', { id => $self->need_arg( $id, 'evidence ID' ) } );
	my $bytes  = decode_base64( $result->{content} );
	my $path   = $self->_write_document( $opt->{output}, 0, $result->{row}{file_name}, $bytes );
	print STDERR 'evidence '
		. $result->{row}{id}
		. ' sha256 '
		. $result->{row}{sha256}
		. ( defined($path) ? ' ' . $path : '' ) . "\n";
	return if !defined($path);
	my $number = 0;
	foreach my $signature ( @{ $result->{signatures} } ) {
		$number++;
		my $sig_path = $path . ( $number == 1 ? '' : '.' . $number ) . '.sig';
		write_file( $sig_path, { binmode => ':raw', err_mode => 'quiet' }, $signature )
			or die( 'could not write "' . $sig_path . '": ' . $OS_ERROR . "\n" );
		print STDERR 'signature ' . $sig_path . "\n";
	}

	return;
} ## end sub action_get

sub action_sign {
	my ( $self, $opt, $id ) = @_;

	$id = $self->need_arg( $id, 'evidence ID' );
	my $signing_key = $self->signing_key($opt);
	my $result      = $self->call( 'evidence.get', { id => $id } );
	$self->_sign_document( $signing_key, $id, decode_base64( $result->{content} ), undef );

	return;
} ## end sub action_sign

sub action_verify {
	my ( $self, $opt, $file ) = @_;

	$file = $self->need_arg( $file, 'file' );
	my $bytes = read_file( $file, binmode => ':raw', err_mode => 'quiet' );
	die( 'could not read "' . $file . '": ' . $OS_ERROR . "\n" ) if !defined($bytes);
	my @signature_files = @{ $self->split_list( $opt->{signature} ) // [] };
	@signature_files = ( $file . '.sig' ) if !@signature_files && -e $file . '.sig';
	my @signatures;
	foreach my $signature_file (@signature_files) {
		my $signature = read_file( $signature_file, binmode => ':raw', err_mode => 'quiet' );
		die( 'could not read "' . $signature_file . '": ' . $OS_ERROR . "\n" ) if !defined($signature);
		push( @signatures, $signature );
	}

	my $result = $self->call( 'evidence.verify', { sha256 => sha256_hex($bytes), signatures => \@signatures } );
	if ( $self->json_mode ) {
		$self->print_json($result);
	} else {
		print 'sha256 ' . $result->{sha256} . "\n";
		if ( !defined( $result->{matches}[0] ) ) {
			print "no evidence the server made, or that you may see, has this hash\n";
		} else {
			print "made by the server as...\n";
			$self->print_table(
				columns => [qw(id ctime created_by format label instances signatures)],
				rows    => [
					map {
						{ %{$_}, instances => scalar( @{ $_->{instances} } ) }
					} @{ $result->{matches} }
				]
			);
		} ## end else [ if ( !defined( $result->{matches}[0] ) ) ]
		if ( defined( $result->{signatures}[0] ) ) {
			print "\nsignatures...\n";
			my @rows;
			foreach my $index ( 0 .. $#{ $result->{signatures} } ) {
				push( @rows, { file => $signature_files[$index], %{ $result->{signatures}[$index] } } );
			}
			$self->print_table( columns => [qw(file valid fingerprint user key_status error)], rows => \@rows );
		}
	} ## end else [ if ( $self->json_mode ) ]
	# Exits non-zero if it does not check out, for scripts.
	exit 1 if !defined( $result->{matches}[0] ) || grep { !$_->{valid} } @{ $result->{signatures} };

	return;
} ## end sub action_verify

1;
