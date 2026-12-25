// Makes samples/locked-check.pdf, a PDF that opens with the password "book".
// Run: swift script/make_locked_pdf.swift
import AppKit
import PDFKit

let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 595))
view.string = "\n\nThis page was behind a password."
view.font = .systemFont(ofSize: 24)
let pdf = PDFDocument(data: view.dataWithPDF(inside: view.bounds))!
pdf.write(
  to: URL(fileURLWithPath: "samples/locked-check.pdf"),
  withOptions: [.ownerPasswordOption: "owner", .userPasswordOption: "book"])
