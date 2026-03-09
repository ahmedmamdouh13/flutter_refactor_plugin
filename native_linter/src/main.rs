use clap::Parser;
use serde::{Deserialize, Serialize};
use std::fs;
use std::io::{self, BufRead, Write};
use std::path::PathBuf;
use tree_sitter::Node;
use walkdir::WalkDir;

mod fix;

#[derive(Parser, Debug)]
#[command(author, version, about, long_about = None)]
struct Args {
    /// Path to the file or directory to lint
    #[arg(short, long, default_value = ".")]
    path: PathBuf,

    /// Output format (json or text)
    #[arg(short, long, default_value = "text")]
    format: String,

    /// Run fix generation
    #[arg(long, default_value_t = false)]
    fix: bool,

    /// Offset for fix generation
    #[arg(long, default_value_t = 0)]
    offset: usize,

    /// Length for fix generation
    #[arg(long, default_value_t = 0)]
    length: usize,

    /// Run in server mode
    #[arg(long, default_value_t = false)]
    server: bool,
}

#[derive(Deserialize, Debug)]
struct ServerRequest {
    id: u64,
    method: String, // "analyze" or "fix"
    file: String,
    content: Option<String>,
    offset: Option<usize>,
    length: Option<usize>,
}

#[derive(Serialize, Debug)]
struct ServerResponse<T> {
    id: u64,
    result: Option<T>,
    error: Option<String>,
}

#[derive(Serialize, Debug)]
struct Diagnostic {
    file: String,
    line: usize,
    column: usize,
    message: String,
    offset: usize,
    length: usize,
}

const STRUCTURAL_WIDGETS: &[&str] = &[
    "MaterialApp",
    "Scaffold",
    "Column",
    "Row",
    "Stack",
    "Padding",
    "Center",
    "Align",
    "SizedBox",
    "Expanded",
    "Flexible",
    "Spacer",
    "SafeArea",
    "SingleChildScrollView",
    "ListView",
    "GridView",
    "Wrap",
    "ConstrainedBox",
    "AspectRatio",
    "FractionallySizedBox",
    "IntrinsicHeight",
    "IntrinsicWidth",
    "CustomScrollView",
    "NestedScrollView",
    "IndexedStack",
    "PageView",
    "RichText",
];

const IGNORED_NON_WIDGETS: &[&str] = &[
    "EdgeInsets",
    "EdgeInsetsGeometry",
    "EdgeInsetsDirectional",
    "Color",
    "Colors",
    "TextStyle",
    "BoxDecoration",
    "BorderRadius",
    "InputDecoration",
    "IconData",
    "Key",
    "GlobalKey",
    "ValueKey",
    "TextEditingController",
    "FocusNode",
    "ScrollController",
    "AnimationController",
    "Curve",
    "Curves",
    "Duration",
    "Alignment",
    "AlignmentGeometry",
    "AlignmentDirectional",
    "TextTheme",
    "ThemeData",
    "ColorScheme",
    "Locale",
    "TextDirection",
    "Border",
    "BorderSide",
    "Matrix4",
    "Offset",
    "Size",
    "Rect",
    "Paint",
    "Path",
    "Canvas",
    "TextPainter",
    "TextSpan",
];

fn main() -> anyhow::Result<()> {
    let args = Args::parse();

    if args.server {
        return run_server();
    }

    let mut diagnostics = Vec::new();

    // Check if we are in fix mode
    if args.fix {
        if !args.path.is_file() {
            anyhow::bail!("Fix mode requires a single file path");
        }
        let source_code = fs::read_to_string(&args.path)?;
        if let Some(fix_result) = fix::generate_fix(&source_code, args.offset, args.length) {
            println!("{}", serde_json::to_string(&fix_result)?);
        } else {
            eprintln!("Could not generate fix for the given range.");
        }
        return Ok(());
    }

    let mut parser = tree_sitter::Parser::new();
    parser.set_language(tree_sitter_dart::language())?;

    // Walk directory or check single file
    if args.path.is_file() {
        process_file(&args.path, &mut parser, &mut diagnostics)?;
    } else {
        for entry in WalkDir::new(&args.path)
            .into_iter()
            .filter_map(|e| e.ok())
            .filter(|e| e.path().extension().map_or(false, |ext| ext == "dart"))
        {
            process_file(entry.path(), &mut parser, &mut diagnostics)?;
        }
    }

    if args.format == "json" {
        println!("{}", serde_json::to_string_pretty(&diagnostics)?);
    } else {
        for d in diagnostics {
            println!("{}:{}:{}: {}", d.file, d.line, d.column, d.message);
        }
    }

    Ok(())
}

fn run_server() -> anyhow::Result<()> {
    let stdin = io::stdin();
    let mut stdout = io::stdout();

    for line in stdin.lock().lines() {
        let line = line?;
        if line.trim().is_empty() {
            continue;
        }

        let req: ServerRequest = match serde_json::from_str(&line) {
            Ok(r) => r,
            Err(e) => {
                eprintln!("Failed to parse request: {}", e);
                continue;
            }
        };

        if req.method == "analyze" {
            let mut diagnostics = Vec::new();
            let mut parser = tree_sitter::Parser::new();
            parser.set_language(tree_sitter_dart::language())?;

            let source = if let Some(c) = req.content {
                c
            } else {
                match fs::read_to_string(&req.file) {
                    Ok(s) => s,
                    Err(e) => {
                         let resp = ServerResponse::<Vec<Diagnostic>> {
                            id: req.id,
                            result: None,
                            error: Some(format!("Failed to read file: {}", e)),
                        };
                        println!("{}", serde_json::to_string(&resp)?);
                        stdout.flush()?;
                        continue;
                    }
                }
            };

            let tree = parser.parse(&source, None).unwrap();
            let root_node = tree.root_node();
            check_node(root_node, &source, req.file.clone(), &mut diagnostics, false);

            let resp = ServerResponse {
                id: req.id,
                result: Some(diagnostics),
                error: None,
            };
            println!("{}", serde_json::to_string(&resp)?);
            stdout.flush()?;

        } else if req.method == "fix" {
             let offset = req.offset.unwrap_or(0);
             let length = req.length.unwrap_or(0);
             
             let source = if let Some(c) = req.content {
                c
            } else {
                match fs::read_to_string(&req.file) {
                    Ok(s) => s,
                    Err(e) => {
                         let resp = ServerResponse::<fix::FixResult> {
                            id: req.id,
                            result: None,
                            error: Some(format!("Failed to read file: {}", e)),
                        };
                        println!("{}", serde_json::to_string(&resp)?);
                        stdout.flush()?;
                        continue;
                    }
                }
            };

            if let Some(fix_result) = fix::generate_fix(&source, offset, length) {
                let resp = ServerResponse {
                    id: req.id,
                    result: Some(fix_result),
                    error: None,
                };
                println!("{}", serde_json::to_string(&resp)?);
            } else {
                let resp = ServerResponse::<fix::FixResult> {
                    id: req.id,
                    result: None,
                    error: Some("Could not generate fix".to_string()),
                };
                println!("{}", serde_json::to_string(&resp)?);
            }
            stdout.flush()?;
        } else {
             let resp = ServerResponse::<()> {
                id: req.id,
                result: None,
                error: Some(format!("Unknown method: {}", req.method)),
            };
            println!("{}", serde_json::to_string(&resp)?);
            stdout.flush()?;
        }
    }
    Ok(())
}

fn process_file(
    path: &std::path::Path,
    parser: &mut tree_sitter::Parser,
    diagnostics: &mut Vec<Diagnostic>,
) -> anyhow::Result<()> {
    let source_code = fs::read_to_string(path)?;
    let tree = parser.parse(&source_code, None).unwrap();
    let root_node = tree.root_node();
    
    // DEBUG: Print tree
    // println!("{}", root_node.to_sexp());

    check_node(root_node, &source_code, path.to_string_lossy().to_string(), diagnostics, false);

    Ok(())
}

fn check_node(
    node: Node,
    source: &str,
    filename: String,
    diagnostics: &mut Vec<Diagnostic>,
    inside_widget_method: bool,
) {
    let mut is_widget_method = inside_widget_method;

    if node.kind() == "class_member_definition" {
        // Check if it has a return type of Widget
        // Traverse children to find method_signature -> function_signature -> type_identifier
        let mut cursor = node.walk();
        for child in node.children(&mut cursor) {
             if child.kind() == "method_signature" {
                  let mut sig_cursor = child.walk();
                  for sig_child in child.children(&mut sig_cursor) {
                       if sig_child.kind() == "function_signature" {
                            let mut func_cursor = sig_child.walk();
                            for func_child in sig_child.children(&mut func_cursor) {
                                if func_child.kind() == "type_identifier" {
                                     if get_text(func_child, source).contains("Widget") {
                                         is_widget_method = true;
                                     }
                                }
                            }
                       }
                  }
             }
        }
    }
    
    // DEBUG: Print node kind
    // if is_widget_method {
    //    println!("Node kind inside widget method: {}", node.kind());
    // }

    if is_widget_method && (
        node.kind() == "instance_creation_expression" 
        || node.kind() == "constructor_invocation"
        // Re-enabled member_access but will filter in check_widget_violation
        || node.kind() == "member_access"
        || node.kind() == "const_object_expression" 
    ) {
        check_widget_violation(node, source, &filename, diagnostics);
    }

    let mut cursor = node.walk();
    for child in node.children(&mut cursor) {
        check_node(child, source, filename.clone(), diagnostics, is_widget_method);
    }
}

fn check_widget_violation(
    node: Node,
    source: &str,
    filename: &String,
    diagnostics: &mut Vec<Diagnostic>,
) {
    // 1. Get Widget Name
    let type_name;

    if node.kind() == "member_access" {
        // Handle member_access: (member_access (identifier) (selector ...))
        // We only care if it's a constructor call (has arguments).
        // Check for 'argument_part' in selector.
        
        let mut has_arguments = false;
        let mut cursor = node.walk();
        for child in node.children(&mut cursor) {
             // In some versions, 'selector' wraps 'argument_part'.
             // In others, 'argument_part' is direct.
             if child.kind() == "argument_part" {
                 has_arguments = true;
             } else if child.kind() == "selector" {
                 // Check if selector has argument_part child
                 if child.to_sexp().contains("argument_part") {
                     has_arguments = true;
                 }
             }
        }
        
        if !has_arguments {
             return;
        }

        if let Some(child) = node.child(0) {
            type_name = get_text(child, source);
            
            // Check naming convention: Must start with Uppercase to be a Widget class
            if let Some(first_char) = type_name.chars().next() {
                if !first_char.is_uppercase() {
                    // Likely a method call (e.g. _buildAppBar)
                    return;
                }
            }
        } else {
            return;
        }
    } else if node.kind() == "const_object_expression" {
         let mut found_type = None;
         let mut cursor = node.walk();
         for child in node.children(&mut cursor) {
             if child.kind() == "type_identifier" || child.kind() == "identifier" {
                 found_type = Some(get_text(child, source));
                 break;
             }
         }
         if let Some(t) = found_type {
             type_name = t;
         } else {
             return;
         }
    } else {
        let constructor_name_node = node.child_by_field_name("constructor_name");
        if let Some(cn) = constructor_name_node {
            if let Some(type_node) = cn.child_by_field_name("type") {
                 type_name = get_text(type_node, source);
            } else {
                return;
            }
        } else {
            return;
        }
    }


    // 2. Check if it's ignored (non-widget)
    if IGNORED_NON_WIDGETS.contains(&type_name.as_str()) {
        return;
    }

    if STRUCTURAL_WIDGETS.contains(&type_name.as_str()) {
        return;
    }

    let parent = node.parent();
    if let Some(parent) = parent {
        if parent.kind() == "return_statement" || parent.kind() == "function_body" {
            return;
        }

        let mut ancestor = Some(parent);
        while let Some(curr) = ancestor {
            // // println!("Ancestor kind: {}", curr.kind()); // DEBUG
            
            // Check if ancestor is a widget
            let mut ancestor_type_name = None;

            if curr.kind() == "member_access" {
                 if let Some(child) = curr.child(0) {
                     ancestor_type_name = Some(get_text(child, source));
                 }
            } else if curr.kind() == "const_object_expression" {
                 let mut cursor = curr.walk();
                 for child in curr.children(&mut cursor) {
                     if child.kind() == "type_identifier" || child.kind() == "identifier" {
                         ancestor_type_name = Some(get_text(child, source));
                         break;
                     }
                 }
            } else if curr.kind() == "instance_creation_expression" || curr.kind() == "constructor_invocation" {
                let parent_constructor_name = curr.child_by_field_name("constructor_name");
                if let Some(pcn) = parent_constructor_name {
                     if let Some(ptype) = pcn.child_by_field_name("type") {
                         ancestor_type_name = Some(get_text(ptype, source));
                     }
                }
            }

            if let Some(ptname) = ancestor_type_name {
                  // Found parent widget
                  
                  if STRUCTURAL_WIDGETS.contains(&ptname.as_str()) {
                     // Parent is Structural.
                     // And current node is Presentation (checked earlier).
                     // VIOLATION: Presentation logic inside Layout widget.
                     report_diagnostic(node, filename, diagnostics);
                     return;
                 }
                 
                 // Parent is NOT structural (e.g. Container). 
                 // Presentation inside Presentation is acceptable (encapsulated).
                 return;
            }

            if curr.kind() == "method_declaration" { // Or class_member_definition?
                break;
            }
            // Add loop limit or break if root
            if curr.kind() == "class_body" {
                break;
            }
            
            ancestor = curr.parent();
        }
    }
}

fn report_diagnostic(node: Node, filename: &String, diagnostics: &mut Vec<Diagnostic>) {
    let start_position = node.start_position();
    diagnostics.push(Diagnostic {
        file: filename.clone(),
        line: start_position.row + 1,
        column: start_position.column + 1,
        message: "Avoid implementing styling and presentation logic inside layout widgets.".to_string(),
        offset: node.start_byte(),
        length: node.end_byte() - node.start_byte(),
    });
}

fn get_text(node: Node, source: &str) -> String {
    source[node.start_byte()..node.end_byte()].to_string()
}
