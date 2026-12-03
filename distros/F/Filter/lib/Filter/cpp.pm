package Filter::cpp;
 
use Filter::Util::Exec ;
use Filter::Util::Call ;
use Config ;
use strict;
use warnings;

our $VERSION = '1.66' ;

my $cpp;
my $sep;
my $cppcmd;
if ($^O eq 'MSWin32') {
    $cpp = 'cpp.exe' ;
    $sep = ';';
}
else {
    ($cpp) = ($Config{cppstdin} || '') =~ /^(\S+)/;
    $sep = ':';
    if ($cpp and $cpp ne 'UNKNOWN') {
        $cppcmd = "$Config{cppstdin} $Config{cppminus}";
    }
    else {
        # perl built without a cppstdin: try plain cpp from PATH
        $cpp = 'cpp';
        $cppcmd = 'cpp -';
    }
}

if (! $cpp) {
    require Carp;
    Carp::croak ("Cannot find cpp\n");
}

# Check if cpp is installed
if ( ! -x $cpp) {
    my $foundCPP = 0 ;
    foreach my $dir (split($sep, $ENV{PATH}), '')
    {
        if (-x "$dir/$cpp")
        {
            $foundCPP = 1;
            last ;
        }
    }

    if (! $foundCPP) {
        require Carp;
        Carp::croak("Cannot find cpp\n");
    }
}

# cpp directives. Every other '#' (perl comments, $#array, qw(# ...),
# s#a#b#, ...) is hidden from cpp, so cpp neither rejects it as an
# invalid directive nor strips it.
my $directive = qr/^[ \t]*\#[ \t]*
    (?:define|elif|else|endif|error|if|ifdef|ifndef|include|line|pragma|undef|warning)
    \b/x;

sub import 
{ 
    my($self, @args) = @_ ;

    # Filters are stacked: the first added is closest to the file.
    # 1. escape '%' and non-directive '#' before cpp sees the source
    filter_add(sub {
        my $status = filter_read();
        if ($status > 0 && $_ !~ $directive) {
            s/%/%25/g;
            s/#/%23/g;
        }
        $status;
    });

    # 2. cpp
    if ($^O eq 'MSWin32') {
        Filter::Util::Exec::filter_add ($self, 'cmd', '/c', 
		"cpp.exe 2>nul") ;
    }
    else {
        Filter::Util::Exec::filter_add ($self, 'sh', '-c', 
		"$cppcmd 2>/dev/null") ;
    }

    # 3. undo the escapes. cpp's own "# 1 <file>" line markers are kept
    #    for perl to track the line numbers.
    filter_add(sub {
        my $status = filter_read();
        if ($status > 0) {
            s/%23/#/g;
            s/%25/%/g;
        }
        $status;
    });
}

1 ;
__END__

=head1 NAME

Filter::cpp - cpp source filter

=head1 SYNOPSIS

    use Filter::cpp ;

=head1 DESCRIPTION

This source filter pipes the current source file through the C
pre-processor (cpp) if it is available.

As with all source filters its scope is limited to the current source
file only. Every file you want to be processed by the filter must have a

    use Filter::cpp ;

near the top.

Only cpp directive lines (C<#define>, C<#if>, C<#include>, ...) are
seen by cpp as such. All other C<#> characters, e.g. perl comments
and C<$#array>, are passed through unchanged. To do so, C<%23> and
C<%25> are used as escapes for C<#> and C<%> while cpp runs, so these
sequences inside a C<#define> body expand to C<#> and C<%>.

Here is an example script which uses the filter:

    use Filter::cpp ;

    #define FRED 1
    $a = 2 + FRED ;
    print "a = $a\n" ;
    #ifdef FRED
    print "Hello FRED\n" ;
    #else
    print "Where is FRED\n" ;
    #endif

And here is what it will output:

    a = 3
    Hello FRED

This example below, provided by Michael G Schwern, shows a clever way
to get Perl to use a C pre-processor macro when the Filter::cpp module
is available, or to use a Perl sub when it is not.

    # use Filter::cpp if we can.
    BEGIN { eval 'use Filter::cpp' }

    sub PRINT {
        my($string) = shift;

    #define PRINT($string) \
        (print $string."\n")
    }
     
    PRINT("Mu");

Look at Michael's Tie::VecArray module for a practical use.

=head1 AUTHOR

Paul Marquess 

=head1 DATE

11th December 1995.

=cut

