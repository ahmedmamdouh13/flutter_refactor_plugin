use tree_sitter::{Node, Parser};
use std::collections::HashSet;
use serde::Serialize;

#[derive(Serialize, Debug)]
pub struct FixResult {
    pub replacement: String,
    pub insertion: String,
}

pub fn generate_fix(source: &str, offset: usize, length: usize) -> Option<FixResult> {
    let mut parser = Parser::new();
    parser.set_language(tree_sitter_dart::language()).unwrap();
    let tree = parser.parse(source, None).unwrap();
    let root = tree.root_node();

    // 1. Find the node to extract
    let raw_node = find_node_at_range(root, offset, offset + length)?;
    // Normalize: If we grabbed a child or weird node, try to get the full widget call
    let node = normalize_node(raw_node);
    
    // 2. Analyze usages
    let (params, args) = analyze_usages(node, source);

    // 3. Generate Method Name
    let mut method_name = derive_method_name(node, source);
    
    // Check for collisions
    let mut class_node_opt = None;
    let mut curr = node.parent();
    while let Some(parent) = curr {
        if parent.kind() == "class_definition" {
            class_node_opt = Some(parent);
            break;
        }
        curr = parent.parent();
    }
    
    if let Some(class_node) = class_node_opt {
        let mut existing_methods = HashSet::new();
        if let Some(body) = class_node.child_by_field_name("body") {
             let mut cursor = body.walk();
             for member in body.children(&mut cursor) {
                  let mut method_node = None;
                  if member.kind() == "method_declaration" {
                      method_node = Some(member);
                  } else if member.kind() == "class_member_definition" {
                       let mut m_cursor = member.walk();
                       for child in member.children(&mut m_cursor) {
                           if child.kind() == "method_declaration" {
                               method_node = Some(child);
                               break;
                           }
                           if child.kind() == "declaration" {
                               let mut d_cursor = child.walk();
                               for d_child in child.children(&mut d_cursor) {
                                   if d_child.kind() == "method_declaration" {
                                       method_node = Some(d_child);
                                       break;
                                   }
                               }
                           }
                       }
                   }
                  
                  if let Some(m) = method_node {
                       if let Some(name_node) = m.child_by_field_name("name") {
                            let name = get_text(name_node, source);
                            existing_methods.insert(name);
                       }
                  }
             }
        }
        
        if existing_methods.contains(&method_name) {
             let original_name = method_name.clone();
             let mut suffix = 1;
             loop {
                  suffix += 1;
                  let candidate = format!("{}{}", original_name, suffix);
                  if !existing_methods.contains(&candidate) {
                       method_name = candidate;
                       break;
                  }
             }
        }
    }
    
    // 4. Generate Code
    let method_code = generate_method_code(&method_name, &params, source, node);
    let call_code = generate_call_code(&method_name, &args);

    Some(FixResult {
        replacement: call_code,
        insertion: method_code,
    })
}

fn normalize_node(node: Node) -> Node {
    // If it's already a good node, return it
    let k = node.kind();
    if k == "instance_creation_expression" || k == "constructor_invocation" || k == "const_object_expression" {
        return node;
    }
    
    // If it's member_access or identifier, it might be part of a call.
    // But verify if it's the root of the widget expression.
    // If parent is named_argument or list_literal or argument_list, then this node IS the expression.
    // In that case, we keep it (even if it is member_access).
    
    if let Some(parent) = node.parent() {
        let pk = parent.kind();
        if pk == "named_argument" || pk == "list_literal" || pk == "argument_list" || pk == "return_statement" {
             return node;
        }
    }
    
    node
}

fn derive_method_name(node: Node, source: &str) -> String {
    let widget_name = get_widget_name(node, source);
    
    // Strategy 1: Parent Named Argument (e.g. appBar: ...)
    if let Some(parent) = node.parent() {
        if parent.kind() == "named_argument" {
             // Iterate children to find label because field name might fail
             let mut label_name = String::new();
             let mut cursor = parent.walk();
             for child in parent.children(&mut cursor) {
                  if child.kind() == "label" {
                       label_name = get_text(child, source);
                       break;
                  }
             }

             let clean_label = label_name.trim_end_matches(':');
             // Skip generic names
             if !clean_label.is_empty() 
                && clean_label != "child" 
                && clean_label != "children" 
                && clean_label != "body" 
                && clean_label != "home" {
                  let mut chars = clean_label.chars();
                  if let Some(first) = chars.next() {
                       let capitalized = first.to_uppercase().collect::<String>() + chars.as_str();
                       return format!("_build{}", capitalized);
                  }
             }
        }
    }

    // Strategy 2 & 3: Scan content (Text or Icon)
    let mut content_name = None;
    let mut is_button = false;

    // Check if current widget is a button
    if widget_name.contains("Button") || widget_name == "InkWell" || widget_name == "GestureDetector" {
        is_button = true;
    }

    content_name = find_content_name(node, source);

    if let Some(name) = content_name {
        if is_button {
            if name.ends_with("Button") {
                return format!("_build{}", name);
            }
            return format!("_build{}Button", name);
        }
        return format!("_build{}", name);
    }
    
    // Fallback
    format!("_build{}", widget_name)
}

fn find_content_name(node: Node, source: &str) -> Option<String> {
    let kind = node.kind();
    
    // Check Text or Icon
    let name = get_widget_name(node, source);
    // eprintln!("Scanning content: {} ({})", name, kind);
    
    if name == "Text" {
         // Check arguments
         let mut cursor = node.walk();
         for child in node.children(&mut cursor) {
             if child.kind() == "argument_list" || child.kind() == "arguments" {
                  let mut acursor = child.walk();
                  for arg in child.children(&mut acursor) {
                       // arg might be string_literal or argument -> string_literal
                       if arg.kind() == "string_literal" {
                           let content = get_text(arg, source);
                           let clean = content.trim_matches(|c| c == '\'' || c == '"');
                           return sanitize_name(clean);
                       }
                       if arg.kind() == "argument" {
                           // check child
                           if let Some(c) = arg.child(0) {
                               if c.kind() == "string_literal" {
                                   let content = get_text(c, source);
                                   let clean = content.trim_matches(|c| c == '\'' || c == '"');
                                   return sanitize_name(clean);
                               }
                           }
                       }
                  }
             }
         }
    } else if name == "Icon" {
         let mut cursor = node.walk();
         for child in node.children(&mut cursor) {
             if child.kind() == "argument_list" || child.kind() == "arguments" {
                  let mut acursor = child.walk();
                  for arg in child.children(&mut acursor) {
                       // arg might be identifier or property_access or member_access or argument -> ...
                       let mut target = arg;
                       if arg.kind() == "argument" {
                           if let Some(c) = arg.child(0) {
                               target = c;
                           }
                       }
                       
                       let k = target.kind();
                       if k == "property_access" || k == "identifier" || k == "member_access" {
                           let text = get_text(target, source);
                           if let Some(idx) = text.rfind('.') {
                               let icon_name = &text[idx+1..];
                               if let Some(sanitized) = sanitize_name(icon_name) {
                                   return Some(format!("{}Icon", sanitized));
                               }
                           } else {
                               if let Some(sanitized) = sanitize_name(&text) {
                                   return Some(format!("{}Icon", sanitized));
                               }
                           }
                       }
                  }
             }
         }
    }
    
    // Recurse
    let mut cursor = node.walk();
    for child in node.children(&mut cursor) {
        if let Some(res) = find_content_name(child, source) {
            return Some(res);
        }
    }
    
    None
}

fn sanitize_name(input: &str) -> Option<String> {
    // Split by non-alphanumeric, capitalize each part, join
    let parts: Vec<String> = input.split(|c: char| !c.is_alphanumeric())
        .filter(|s| !s.is_empty())
        .map(|s| {
            let mut chars = s.chars();
            if let Some(first) = chars.next() {
                first.to_uppercase().collect::<String>() + chars.as_str()
            } else {
                String::new()
            }
        })
        .collect();
        
    let joined = parts.join("");
    if joined.is_empty() {
        return None;
    }
    
    // Limit length
    if joined.len() > 25 {
        return Some(joined[..25].to_string());
    }
    
    Some(joined)
}


fn find_node_at_range<'a>(node: Node<'a>, start: usize, end: usize) -> Option<Node<'a>> {
    if node.start_byte() == start && node.end_byte() == end {
        return Some(node);
    }
    
    let mut cursor = node.walk();
    for child in node.children(&mut cursor) {
        if child.end_byte() > start && child.start_byte() < end {
             if let Some(n) = find_node_at_range(child, start, end) {
                 return Some(n);
             }
        }
    }
    
    if node.start_byte() <= start && node.end_byte() >= end {
         return Some(node);
    }

    None
}

struct VariableInfo {
    name: String,
    type_name: String,
}

fn analyze_usages<'a>(node: Node<'a>, source: &str) -> (Vec<VariableInfo>, Vec<String>) {
    // dump_tree(node, source, 0);

    let mut used_vars = HashSet::new();
    let mut identifiers = Vec::new();
    
    collect_identifiers(node, &mut identifiers);
    
    // Filter identifiers
    for id_node in identifiers {
        let name = get_text(id_node, source);
        
        if let Some(parent) = id_node.parent() {
             let pkind = parent.kind();
             if pkind == "constructor_name" || pkind == "type_name" {
                 continue;
             }
             if pkind == "named_type" {
                 continue;
             }
             if name.chars().next().map_or(false, |c| c.is_uppercase()) {
                 continue;
             }
        }

        if let Some(var_info) = resolve_variable(id_node, source) {
             if !used_vars.contains(&var_info.name) {
                 used_vars.insert(var_info.name.clone());
             }
        }
    }

    // Re-scan to get them in order of appearance
    let mut params = Vec::new();
    let mut args = Vec::new();
    let mut seen = HashSet::new();
    
    let mut all_ids = Vec::new();
    collect_identifiers(node, &mut all_ids);
    
    for id in all_ids {
        let name = get_text(id, source);
        // Apply same filters
        if let Some(parent) = id.parent() {
             let pkind = parent.kind();
             if pkind == "constructor_name" || pkind == "type_name" || pkind == "named_type" {
                 continue;
             }
             if name.chars().next().map_or(false, |c| c.is_uppercase()) {
                 continue;
             }
        }

        if let Some(info) = resolve_variable(id, source) {
             if !seen.contains(&info.name) {
                 seen.insert(info.name.clone());
                 args.push(info.name.clone());
                 params.push(info);
             }
        }
    }

    (params, args)
}


fn collect_identifiers<'a>(node: Node<'a>, list: &mut Vec<Node<'a>>) {
    let kind = node.kind();
    
    if kind == "property_access" {
        if let Some(obj) = node.child_by_field_name("object") {
             collect_identifiers(obj, list);
        }
        return;
    }
    
    if kind == "named_argument" {
         let mut cursor = node.walk();
         for child in node.children(&mut cursor) {
             if child.kind() != "label" {
                 collect_identifiers(child, list);
             }
         }
         return;
    }

    if kind == "selector" {
         let mut cursor = node.walk();
         for child in node.children(&mut cursor) {
             let k = child.kind();
             if k != "unconditional_assignable_selector" && k != "conditional_assignable_selector" {
                 collect_identifiers(child, list);
             }
         }
         return;
    }
    
    if kind == "identifier" {
         list.push(node);
    }
    
    let mut cursor = node.walk();
    for child in node.children(&mut cursor) {
        collect_identifiers(child, list);
    }
}

fn resolve_variable(node: Node, source: &str) -> Option<VariableInfo> {
    let name = get_text(node, source);
    // eprintln!("Resolving variable: {}", name);
    
    // 1. Check method parameters (existing logic)
    let mut curr = node.parent();
    while let Some(parent) = curr {
        if parent.kind() == "method_declaration" {
             // ... existing logic ...
             if let Some(params) = parent.child_by_field_name("parameters") {
                 let mut cursor = params.walk();
                 for child in params.children(&mut cursor) {
                      let param_name_node = child.child_by_field_name("name");
                      if let Some(pn) = param_name_node {
                          let pname = get_text(pn, source);
                          if pname == name {
                                // Extract type
                                let mut found_type = "dynamic".to_string();
                                if child.kind() == "simple_formal_parameter" {
                                    if let Some(t) = child.child_by_field_name("type") {
                                        found_type = get_text(t, source);
                                    } else {
                                        // Sometimes type is not a named field? Scan children
                                        let mut c_cursor = child.walk();
                                        for c_child in child.children(&mut c_cursor) {
                                            if c_child.kind() == "type_identifier" || c_child.kind() == "type_name" || c_child.kind() == "builtin_type" {
                                                found_type = get_text(c_child, source);
                                                break;
                                            }
                                        }
                                    }
                                } else {
                                     let mut cursor = child.walk();
                                     for sub in child.children(&mut cursor) {
                                         if sub.kind() == "type_identifier" {
                                             found_type = get_text(sub, source);
                                             break;
                                         }
                                         if sub.kind() == "simple_formal_parameter" {
                                             if let Some(t) = sub.child_by_field_name("type") {
                                                 found_type = get_text(t, source);
                                             } else {
                                                // Scan children of sub
                                                let mut c_cursor = sub.walk();
                                                for c_child in sub.children(&mut c_cursor) {
                                                    if c_child.kind() == "type_identifier" || c_child.kind() == "type_name" || c_child.kind() == "builtin_type" {
                                                        found_type = get_text(c_child, source);
                                                        break;
                                                    }
                                                }
                                             }
                                             break;
                                         }
                                     }
                                }
                                return Some(VariableInfo { name, type_name: found_type });
                          }
                      } else {
                          // Child might be simple_formal_parameter directly or wrapped
                          // Iterate children of parameter list
                          // Usually params -> (simple_formal_parameter)*
                          // If we are here, child IS the parameter.
                          // Check if child is simple_formal_parameter
                           if child.kind() == "simple_formal_parameter" {
                               if let Some(pn) = child.child_by_field_name("name") {
                                   let pname = get_text(pn, source);
                                   if pname == name {
                                        let mut found_type = "dynamic".to_string();
                                        if let Some(t) = child.child_by_field_name("type") {
                                            found_type = get_text(t, source);
                                        }
                                        return Some(VariableInfo { name, type_name: found_type });
                                   }
                               }
                           }
                      }
                 }
             }
             break; 
        }
        curr = parent.parent();
    }
    
    // 2. Check local variables (initialized_variable_definition)
    let mut curr = node.parent();
    while let Some(parent) = curr {
        if parent.kind() == "local_variable_declaration" {
             // We are inside a declaration, check if we are using a previously declared var?
             // No, we need to find declarations *before* this usage in the same scope.
             // Tree-sitter doesn't give us scope easily without traversing up and checking siblings.
        }
        
        // Check block or function body
        if parent.kind() == "block" {
             let mut cursor = parent.walk();
             for child in parent.children(&mut cursor) {
                  // Stop if we reached the statement containing our node
                  if child.end_byte() >= node.start_byte() {
                      break;
                  }
                  
                  if child.kind() == "local_variable_declaration" {
                       // child -> (final_builtin) type (initialized_variable_definition name value)
                       // or (var_builtin) (initialized_variable_definition name value)
                       let mut d_cursor = child.walk();
                       for d_child in child.children(&mut d_cursor) {
                            if d_child.kind() == "initialized_variable_definition" {
                                 if let Some(name_node) = d_child.child_by_field_name("name") {
                                      if get_text(name_node, source) == name {
                                           // Found match!
                                           // Find type in the declaration
                                           let mut type_name = "dynamic".to_string();
                                           // Check type field of declaration
                                           if let Some(t) = child.child_by_field_name("type") {
                                               type_name = get_text(t, source);
                                           } else {
                                               // Try to find type in declaration children
                                                let mut t_cursor = child.walk();
                                                for t_child in child.children(&mut t_cursor) {
                                                     if t_child.kind() == "type_identifier" || t_child.kind() == "type_name" || t_child.kind() == "builtin_type" || t_child.kind() == "nullable_type" {
                                                         type_name = get_text(t_child, source);
                                                         break;
                                                     }
                                                }
                                           }
                                           return Some(VariableInfo { name, type_name });
                                      }
                                 }
                            }
                       }
                  }
             }
        }
        curr = parent.parent();
    }

    // 3. Check Class Fields
    let mut curr = node.parent();
    while let Some(parent) = curr {
        if parent.kind() == "class_body" {
             let mut cursor = parent.walk();
             for child in parent.children(&mut cursor) {
                  let mut target = child;
                  if child.kind() == "class_member_definition" {
                       let mut c_cursor = child.walk();
                       for c_child in child.children(&mut c_cursor) {
                           if c_child.kind() == "declaration" || c_child.kind() == "method_declaration" {
                               target = c_child;
                               break;
                           }
                       }
                  }

                  if target.kind() == "declaration" {
                       // Check field declaration
                       // declaration -> (final_builtin) type (initialized_identifier_list (initialized_identifier name))
                       // or just identifier list
                       
                       let mut d_cursor = target.walk();
                       for sub in target.children(&mut d_cursor) {
                            if sub.kind() == "initialized_identifier_list" {
                                 let mut i_cursor = sub.walk();
                                 for i_child in sub.children(&mut i_cursor) {
                                      if i_child.kind() == "initialized_identifier" {
                                           let mut name_node = i_child.child_by_field_name("name");
                                           if name_node.is_none() {
                                                let mut ii_cursor = i_child.walk();
                                                for ii_child in i_child.children(&mut ii_cursor) {
                                                    if ii_child.kind() == "identifier" {
                                                        name_node = Some(ii_child);
                                                        break;
                                                    }
                                                }
                                           }
                                           
                                           if let Some(n) = name_node {
                                               let found_name = get_text(n, source);
                                               if found_name == name {
                                                    // Found field! Get type from declaration (parent of list)
                                                    let mut type_name = "dynamic".to_string();
                                                    
                                                    // Re-scan target children to find type
                                                    let mut c_cursor = target.walk();
                                                    for c_child in target.children(&mut c_cursor) {
                                                        if c_child.kind() == "type_identifier" || c_child.kind() == "type_name" || c_child.kind() == "builtin_type" || c_child.kind() == "nullable_type" {
                                                            type_name = get_text(c_child, source);
                                                            break;
                                                        }
                                                    }
                                                    
                                                    return Some(VariableInfo { name, type_name });
                                               }
                                           }
                                      }
                                 }
                            } else if sub.kind() == "identifier" {
                                // field without init?
                                if get_text(sub, source) == name {
                                     let mut type_name = "dynamic".to_string();
                                     let mut c_cursor = target.walk();
                                     for c_child in target.children(&mut c_cursor) {
                                         if c_child.kind() == "type_identifier" || c_child.kind() == "type_name" || c_child.kind() == "builtin_type" || c_child.kind() == "nullable_type" {
                                             type_name = get_text(c_child, source);
                                             break;
                                         }
                                     }
                                     return Some(VariableInfo { name, type_name });
                                }
                            }
                       }
                  } else if target.kind() == "method_declaration" {
                       // Sometimes fields are getters?
                       if let Some(n) = target.child_by_field_name("name") {
                            if get_text(n, source) == name {
                                // It's a method/getter. If it's a getter, we treat it as variable.
                                // If it is a method, we probably shouldn't pass it unless it's a callback?
                                // For now, assume dynamic if it's a getter.
                                let mut type_name = "dynamic".to_string();
                                if let Some(rt) = target.child_by_field_name("return_type") {
                                     type_name = get_text(rt, source);
                                }
                                return Some(VariableInfo { name, type_name });
                            }
                       }
                  }
             }
             break;
        }
        curr = parent.parent();
    }
    
    // Check if name is 'context', default to BuildContext
    if name == "context" {
       return Some(VariableInfo { name, type_name: "BuildContext".to_string() });
    }
    
    Some(VariableInfo { name, type_name: "dynamic".to_string() })
}

fn get_widget_name(node: Node, source: &str) -> String {
    let kind = node.kind();
    if kind == "instance_creation_expression" || kind == "constructor_invocation" {
        if let Some(cn) = node.child_by_field_name("constructor_name") {
            if let Some(ty) = cn.child_by_field_name("type") {
                return get_text(ty, source);
            }
        }
    } else if kind == "const_object_expression" {
        let mut cursor = node.walk();
        for child in node.children(&mut cursor) {
             if child.kind() == "type_identifier" || child.kind() == "identifier" {
                 return get_text(child, source);
             }
        }
    } else if kind == "member_access" {
        // (member_access (identifier) ...)
         if let Some(child) = node.child(0) {
             return get_text(child, source);
         }
    }
    "Widget".to_string()
}

fn generate_method_code(name: &str, params: &Vec<VariableInfo>, source: &str, body_node: Node) -> String {
    let mut code = String::new();
    code.push_str(&format!("\n\n  Widget {}(", name));
    
    for (i, param) in params.iter().enumerate() {
        if i > 0 {
            code.push_str(", ");
        }
        code.push_str(&format!("{} {}", param.type_name, param.name));
    }
    
    code.push_str(") {\n");
    code.push_str("    return ");
    code.push_str(&get_text(body_node, source));
    code.push_str(";\n");
    code.push_str("  }");
    
    code
}

fn generate_call_code(name: &str, args: &Vec<String>) -> String {
    let mut code = String::new();
    code.push_str(name);
    code.push_str("(");
    code.push_str(&args.join(", "));
    code.push_str(")");
    code
}

fn get_text(node: Node, source: &str) -> String {
    source[node.start_byte()..node.end_byte()].to_string()
}

#[cfg(test)]
mod tests {
    use tree_sitter::Parser;

    #[test]
    fn test_resolve_variable_dart() {
        let source = r#"
class MyWidget extends StatelessWidget {
  final String title;
  int _counter = 0;
  const MyWidget({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    return Container(
      child: Column(
        children: [
            Text(title),
            Text(_counter.toString()),
        ],
      ),
      color: Theme.of(context).primaryColor,
    );
  }
}
"#;
        let mut parser = Parser::new();
        parser.set_language(tree_sitter_dart::language()).unwrap();
        let tree = parser.parse(source, None).unwrap();
        let root = tree.root_node();

        // Find usage of 'title', '_counter' and 'context' inside build method
        let mut title_node = None;
        let mut counter_node = None;
        let mut context_node = None;

        // Simple DFS to find identifiers
        let mut stack = vec![root];
        while let Some(node) = stack.pop() {
            if node.kind() == "identifier" {
                let text = super::get_text(node, source);
                if text == "title" {
                     // simplistic check: ensure it's not the declaration
                     if node.parent().unwrap().kind() != "initialized_identifier" {
                         title_node = Some(node);
                     }
                } else if text == "_counter" {
                     if node.parent().unwrap().kind() != "initialized_identifier" {
                         counter_node = Some(node);
                     }
                } else if text == "context" {
                    // skip param declaration
                    if node.parent().unwrap().kind() != "simple_formal_parameter" {
                         context_node = Some(node);
                    }
                }
            }
            
            let mut cursor = node.walk();
            for child in node.children(&mut cursor) {
                stack.push(child);
            }
        }
        
        let info_title = super::resolve_variable(title_node.expect("title node not found"), source).unwrap();
        assert_eq!(info_title.type_name, "String");
        
        let info_counter = super::resolve_variable(counter_node.expect("counter node not found"), source).unwrap();
        assert_eq!(info_counter.type_name, "int");

        let info_ctx = super::resolve_variable(context_node.expect("context node not found"), source).unwrap();
        assert_eq!(info_ctx.type_name, "BuildContext");
    }
}
