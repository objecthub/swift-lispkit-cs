//
//  CSScannerTests.swift
//  LispKitCSTests
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Testing
import LispKit
@testable import LispKitCS

@Suite(.serialized) struct CSScannerTests {

  @Test func identifiersAndKeywords() {
    #expect(tokenSummary("x a-b string->symbol null? set-car! call/cc *global* <point>") ==
            "id:x id:a-b id:string->symbol id:null? id:set-car! id:call/cc id:*global* id:<point>")
    #expect(tokenSummary("if x then y else z") == "kw:if id:x kw:then id:y kw:else id:z")
    #expect(tokenSummary("`in` `+` `1+` `a\\`b`") == "id:in id:+ id:1+ id:a`b")
    #expect(tokenSummary("_ _x x_1 ünïcode") == "id:_ id:_x id:x_1 id:ünïcode")
    #expect(tokenSummary("self") == "id:self")
    #expect(tokenSummary("self", references: true) == "kw:self")
    #expect(tokenSummary("extends where") == "kw:extends id:where")
  }

  @Test func operatorsAndPunctuation() {
    #expect(tokenSummary("a - b") == "id:a p:- id:b")
    #expect(tokenSummary("a -b") == "id:a p:- id:b")
    #expect(tokenSummary("a:=b") == "id:a p::= id:b")
    #expect(tokenSummary("x :: xs") == "id:x p::: id:xs")
    #expect(tokenSummary("xs... p.x") == "id:xs p:... id:p p:. id:x")
    #expect(tokenSummary("a ≠ b ≤ c ≥ d") == "id:a p:!= id:b p:<= id:c p:>= id:d")
    #expect(tokenSummary("¬a ∧ b ∨ c") == "p:! id:a p:&& id:b p:|| id:c")
    #expect(tokenSummary("a × b ÷ c − d") == "id:a p:* id:b p:/ id:c p:- id:d")
    #expect(tokenSummary("#[1] #u8[2] #table[x]") ==
            "p:#[ n:1 p:] p:#u8[ n:2 p:] p:#table[ id:x p:]")
    #expect(tokenSummary("2 ** 3 ^ 4") == "n:2 p:** n:3 p:^ n:4")
    #expect(tokenSummary("x => y") == "id:x p:=> id:y")
    #expect(tokenSummary("a ?? b") == "id:a p:?? id:b")
    #expect(tokenSummary("a?? b") == "id:a?? id:b")
  }

  @Test func numbers() {
    #expect(tokenSummary("1 1.5 .5 1e10 1/3 2i 1.5i") ==
            "n:1 n:1.5 n:0.5 n:10000000000.0 n:1/3 n:0.0+2.0i n:0.0+1.5i")
    #expect(tokenSummary("#x1F #b-101 #e1.5 #i1/3") == "n:31 n:-5 n:3/2 n:0.3333333333333333")
    #expect(tokenSummary("123456789012345678901234567890") == "n:123456789012345678901234567890")
    #expect(tokenSummary("f(1)") == "id:f p:( n:1 p:)")
    #expect(tokenSummary("srfi.1 mylib.1.5") == "id:srfi p:. n:1 id:mylib p:. n:1.5")
    #expect(tokenSummary("[1, xs...]") == "p:[ n:1 p:, id:xs p:... p:]")
  }

  @Test func numberErrors() {
    for source in ["2x", "1.5.2", "2^3", "1-x"] {
      let (tokens, diagnostics) = scan(source)
      #expect(tokens.count == 1, "\(source)")
      #expect(tokens.first?.kind == .error, "\(source)")
      #expect(diagnostics.count == 1, "\(source)")
    }
  }

  @Test func stringsCharsBooleans() {
    #expect(tokenSummary("\"abc\" \"a\\nb\"") == "s:\"abc\" s:\"a\\nb\"")
    #expect(tokenSummary("#\\a #\\space #\\( #\\x41") == "c:#\\a c:#\\space c:#\\( c:#\\A")
    #expect(tokenSummary("#t #f #true #false true") == "b:#t b:#f b:#t b:#f kw:true")
    let (_, diagnostics) = scan("\"abc")
    #expect(diagnostics.count == 1)
    #expect(diagnostics.first?.atEndOfInput == true)
  }

  @Test func stringLineBreaks() {
    // A string literal ends at the end of its line; the next line is scanned normally
    for source in ["x := \"abc\ny", "x := \"abc\r\ny"] {
      let (tokens, diagnostics) = scan(source)
      #expect(diagnostics.count == 1)
      #expect(diagnostics.first?.message.hasPrefix(
        "unterminated string: a string literal cannot contain a line break") == true)
      #expect(diagnostics.first?.pos == CSPosition(line: 1, column: 6))
      #expect(diagnostics.first?.atEndOfInput == false)
      #expect(tokens.map(\.lexeme) == ["x", ":=", "\"abc", "y"])
    }
    // A `\` before the line ending, optionally followed by spaces or tabs, continues the
    // string on the next line; the whitespace around the line ending is dropped (R7RS)
    for source in ["\"ab\\\n  cd\" x", "\"ab\\ \t\r\n \tcd\" x", "\"ab\\\ncd\" x"] {
      let (tokens, diagnostics) = scan(source)
      #expect(diagnostics.isEmpty)
      #expect(tokenSummary(source) == "s:\"abcd\" id:x")
      #expect(tokens.last?.pos.line == 2)
    }
    #expect(tokenSummary("\"a\\\\\" \"\\\\\\n\"") == "s:\"a\\\\\" s:\"\\\\\\n\"")
    // A continuation at the end of the input is incomplete, e.g. in the REPL
    let (_, diagnostics) = scan("\"ab\\\n")
    #expect(diagnostics.count == 1)
    #expect(diagnostics.first?.atEndOfInput == true)
    // Other errors name the reason
    let (_, escape) = scan("\"a\\qb\"")
    #expect(escape.map(\.message) == ["invalid string literal: illegal escape sequence"])
  }

  @Test func comments() {
    #expect(tokenSummary("a // comment\nb") == "id:a id:b")
    #expect(tokenSummary("a /* x /* nested */ y */ b") == "id:a id:b")
    #expect(tokenSummary("a/b") == "id:a/b")
    #expect(tokenSummary("a//b") == "id:a")
    let (_, diagnostics) = scan("a /* unterminated")
    #expect(diagnostics.first?.atEndOfInput == true)
  }

  @Test func whitespaceFlags() {
    let (tokens, _) = scan("a -b\n  + c")
    #expect(tokens.count == 5)
    #expect(tokens[0].spaceBefore && tokens[0].spaceAfter && !tokens[0].newlineBefore)
    #expect(tokens[1].spaceBefore && !tokens[1].spaceAfter)
    #expect(!tokens[2].spaceBefore)
    #expect(tokens[3].newlineBefore && tokens[3].spaceAfter)
    #expect(tokens[4].spaceAfter)
    let (tokens2, _) = scan("a /* x\n y */ b // c\nd")
    #expect(tokens2[1].newlineBefore)
    #expect(tokens2[2].newlineBefore)
  }

  @Test func dates() {
    let (tokens, diagnostics) = scan("#date[2024-01-15] #date[2024-01-15T10:30:05.25Z] " +
                                     "#date[2024-02-29 Europe/Zurich]")
    #expect(diagnostics.isEmpty)
    #expect(tokens.count == 3)
    #expect(tokens[0].date == CSDate(year: 2024, month: 1, day: 15))
    #expect(tokens[1].date == CSDate(year: 2024, month: 1, day: 15, hour: 10, minute: 30,
                                     second: 5, nanosecond: 250000000, zone: "UTC"))
    #expect(tokens[2].date?.zone == "Europe/Zurich")
    for bad in ["#date[2023-02-29]", "#date[2024-13-01]", "#date[2024-01-15T24:00]",
                "#date[2024-1-15]"] {
      let (_, d) = scan(bad)
      #expect(d.count == 1, "\(bad)")
    }
  }

  @Test func references() {
    #expect(tokenSummary("A1 $B$3 AA10 B* *3 A1:C9 B*:D* *1:*3", references: true) ==
            "ref:A1 ref:$B$3 ref:AA10 ref:B* ref:*3 ref:A1:C9 ref:B*:D* ref:*1:*3")
    #expect(tokenSummary("A1x A1-B2 a1 ABCD1", references: true) ==
            "id:A1x id:A1-B2 id:a1 id:ABCD1")
    #expect(tokenSummary("A1", references: false) == "id:A1")
    #expect(tokenSummary("Data.A1", references: true) == "id:Data p:. ref:A1")
    #expect(tokenSummary("[A1: 3]", references: true) == "p:[ ref:A1 p:: n:3 p:]")
    #expect(tokenSummary("a * 3", references: true) == "id:a p:* n:3")
    let (tokens, _) = scan("$AA$10", references: true)
    let ref = tokens[0].reference!
    #expect(ref.from == CSReference.Coordinate(column: 26, row: 9, columnAbsolute: true,
                                               rowAbsolute: true))
    let (tokens2, _) = scan("B*:D*", references: true)
    #expect(tokens2[0].reference?.kind == .column)
    #expect(tokens2[0].reference?.to?.column == 3)
  }

  @Test func sexpressions() {
    #expect(tokenSummary("'(1 2 \"a)\" #\\) (b))") == "q:(1 2 \"a)\" #\\) (b))")
    #expect(tokenSummary("@(+ 1 2) x") == "sx:(+ 1 2) id:x")
    #expect(tokenSummary("'x '3") == "p:' id:x p:' n:3")
    let (_, diagnostics) = scan("'(1 2")
    #expect(diagnostics.first?.atEndOfInput == true)
  }
}
