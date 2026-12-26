[![Actions Status](https://github.com/kfly8/p5-App-PPE/actions/workflows/test.yml/badge.svg?branch=master)](https://github.com/kfly8/p5-App-PPE/actions?workflow=test)
# NAME

ppe - Prettify Perl Error messages

# SYNOPSIS

    % perl ~/foo.pl 2>&1 | ppe
    foo.pl:5: [WARN] (W) Use of uninitialized value in warn

# DESCRIPTION

[ppe](https://metacpan.org/pod/ppe) is a prettifier for Perl error messages.

When you are writing such as following:

    use strict;
    use warnings;

    my $str;
    warn $str;

This code outputs following result:

<div>
    <div><img src="https://raw.githubusercontent.com/kfly8/p5-App-PPE/master/img/example-warnings.png"></div>
</div>

When you are writing such as following:

    use strict;
    use warnings;

    sub f {

This code outputs following result:

<div>
    <div><img src="https://raw.githubusercontent.com/kfly8/p5-App-PPE/master/img/example-critical.png"></div>
</div>

# SEE ALSO

[perldiag](https://metacpan.org/pod/perldiag)
