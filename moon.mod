name = "moonbitstack/moonpsec"

version = "0.5.0"

readme = "README.md"

repository = "https://github.com/moonbitstack/moonpsec"

license = "Apache-2.0"

keywords = [
  "parser",
  "parsers",
  "parser-combinator",
  "parsec",
  "megaparsec",
  "fparsec",
  "grammar",
  "recursive-descent",
  "combinator",
  "lexer",
  "tokenizer",
  "streaming",
  "incremental",
  "backtracking",
  "precedence",
  "expression",
  "error-message",
  "diagnostic",
  "peg",
  "packrat",
  "lr1",
  "ielr",
  "glr",
  "rnglr",
  "sppf",
  "cst",
  "rowan",
  "tree-sitter",
  "lalrpop",
  "menhir",
  "logos",
  "pest",
  "ariadne",
  "sarif",
  "pretty-printer",
  "wadler-lindig",
  "constrained-decoding",
  "bnf",
  "ebnf",
  "json",
  "nom",
  "chumsky",
  "winnow",
]

description = "Five-paradigm parser frontend: combinators, Hopcroft DFA lexer, Warth Packrat PEG, Pager LR(1)/IELR(1), RNGLR/SPPF, Wagner-Graham incremental CST, S-expression queries, Wadler-Lindig formatter, constrained decoding masks, and Ariadne/SARIF diagnostics."

source = "src"

import {
  "moonbitstack/moonast@0.6.0",
  "moonbitstack/moonucd@0.4.0",
  "moonbitstack/moonknob@0.5.0",
}
