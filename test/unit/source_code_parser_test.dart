import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/services/parsers/parsers.dart';

void main() {
  group('Source Code Support (C# & polyglot)', () {
    const parser = CodeDocumentParser();

    test('detects C#, .NET, systems, mobile, web, scripting, and extensionless files', () {
      expect(SourceCodeLanguageRegistry.detect(fileName: 'OrderService.cs')?.id, 'csharp');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'Index.cshtml')?.id, 'razor');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'Domain.fs')?.id, 'fsharp');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'Legacy.vb')?.id, 'vb');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'App.csproj')?.id, 'xml');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'Solution.sln')?.id, 'sln');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'main.rs')?.id, 'rust');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'widget.dart')?.id, 'dart');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'server.tsx')?.id, 'typescript');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'worker.py')?.id, 'python');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'router.go')?.id, 'go');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'Engine.cpp')?.id, 'cpp');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'MainActivity.kt')?.id, 'kotlin');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'AppDelegate.swift')?.id, 'swift');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'schema.sql')?.id, 'sql');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'deploy.ps1')?.id, 'powershell');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'Dockerfile')?.id, 'dockerfile');
      expect(SourceCodeLanguageRegistry.detect(fileName: 'Makefile')?.id, 'makefile');
    });

    test('parses C# file with symbol headings and exact UTF-16 offsets', () {
      const csharpSource = '''
using System;
using System.Threading.Tasks;

namespace Acme.Billing;

public sealed record InvoiceDto(Guid Id, decimal Total);

public class InvoiceService
{
    public async Task<InvoiceDto> CreateInvoiceAsync(decimal amount)
    {
        return new InvoiceDto(Guid.NewGuid(), amount);
    }
}
''';
      expect(parser.canParse(fileName: 'InvoiceService.cs', mimeType: 'text/x-csharp'), isTrue);

      final extracted = parser.parse(
        DocumentParseInput(bytes: Uint8List.fromList(utf8.encode(csharpSource)), fileName: 'InvoiceService.cs', mimeType: 'text/x-csharp'),
      );

      expect(extracted.format, 'code');
      expect(extracted.metadata['language'], 'csharp');
      final headings = extracted.blocks.map((b) => b.heading).whereType<String>().toList();
      expect(headings, contains('namespace Acme.Billing'));
      expect(headings, contains('record InvoiceDto'));
      expect(headings, contains('class InvoiceService'));
      expect(headings, contains('CreateInvoiceAsync'));

      for (final block in extracted.blocks) {
        expect(extracted.rawText.substring(block.startOffset, block.endOffset), block.text);
      }

      final symbols = CodeDocumentParser.extractSymbols(csharpSource, 'csharp');
      expect(symbols.map((s) => s.label), containsAll(['namespace Acme.Billing', 'record InvoiceDto', 'class InvoiceService']));
    });

    test('expands file-type aliases consistently for code, csharp, cpp, rust, python, ts, yaml', () {
      final csharp = SourceCodeLanguageRegistry.expandFileTypeAliases({'csharp'});
      expect(csharp, containsAll(['cs', 'csx', 'razor', 'cshtml']));

      final code = SourceCodeLanguageRegistry.expandFileTypeAliases({'code'});
      expect(code, containsAll(['cs', 'fs', 'vb', 'dart', 'rs', 'ts', 'tsx', 'py', 'go', 'cpp', 'java', 'kt', 'swift', 'sql', 'ps1']));

      final cpp = SourceCodeLanguageRegistry.expandFileTypeAliases({'c++'});
      expect(cpp, containsAll(['cpp', 'hpp', 'cc', 'h']));

      final rs = SourceCodeLanguageRegistry.expandFileTypeAliases({'rust'});
      expect(rs, contains('rs'));
    });

    test('DocumentParserRegistry registers CodeDocumentParser in all default presets', () {
      final registry = DocumentParserRegistry.defaults();
      expect(registry.resolve(fileName: 'Program.cs', mimeType: 'text/x-csharp')?.id, 'code');
      expect(registry.resolve(fileName: 'lib.rs', mimeType: 'text/x-rust')?.id, 'code');
      expect(registry.resolve(fileName: 'Dockerfile', mimeType: 'application/octet-stream')?.id, 'code');
    });
  });
}
