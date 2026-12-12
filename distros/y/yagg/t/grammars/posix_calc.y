%{
/* A desk calculator in the style of the POSIX yacc specification's example */
#include <stdio.h>
#include <ctype.h>
int regs[26];
int base;
int yylex(void);
void yyerror(const char *);
%}

%start list

%union { int a; }

%token <a> DIGIT LETTER

%type <a> expr number

%left '|'
%left '&'
%left '+' '-'
%left '*' '/' '%'
%left UMINUS      /* supplies precedence for unary minus */

%%                /* beginning of rules section */

list : /* empty */
     | list stat '\n'
     | list error '\n'
         {
           yyerrok;
         }
     ;
stat : expr
         {
           (void) printf( "%d\n", $1 );
         }
     | LETTER '=' expr
         {
           regs[$1] = $3;
         }
     ;

expr : '(' expr ')'
         {
           $$ = $2;
         }
     | expr '+' expr
         {
           $$ = $1 + $3;
         }
     | expr '-' expr
         {
           $$ = $1 - $3;
         }
     | expr '*' expr
         {
           $$ = $1 * $3;
         }
     | expr '/' expr
         {
           $$ = $1 / $3;
         }
     | expr '%' expr
         {
           $$ = $1 % $3;
         }
     | expr '&' expr
         {
           $$ = $1 & $3;
         }
     | expr '|' expr
         {
           $$ = $1 | $3;
         }
     | '-' expr %prec UMINUS
         {
           $$ = -$2;
         }
     | LETTER
         {
           $$ = regs[$1];
         }
     | number
     ;

number : DIGIT
         {
           $$ = $1; base = ($1==0) ? 8 : 10;
         }
       | number DIGIT
         {
           $$ = base * $1 + $2;
         }
       ;

%%
int main(void) { return yyparse(); }
int yylex(void) { return getchar(); }
void yyerror(const char *s) { fprintf(stderr, "%s\n", s); }
