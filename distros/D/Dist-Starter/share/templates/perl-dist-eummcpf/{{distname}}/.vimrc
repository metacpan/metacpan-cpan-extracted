let $PERL5LIB = join( filter( map ( [ 'lib', 't/lib', 't/data', 'local/lib/perl5' ], { idx, val -> getcwd() . '/' . val } ), { idx, val -> isdirectory( val ) } ), ':' )  . ':' . $PERL5LIB
let $PATH = join( filter( map ( [ 'local/bin' ], { idx, val -> getcwd() . '/' . val } ), { idx, val -> isdirectory( val ) } ), ':' )  . ':' . $PATH
let &rtp = fnamemodify( getcwd(), ':p' ) . '.vim,' . &rtp
