fn dump_tree(node: Node, source: &str, depth: usize) {
    let indent = "  ".repeat(depth);
    eprintln!("{}{}: {}", indent, node.kind(), get_text(node, source));
    let mut cursor = node.walk();
    for child in node.children(&mut cursor) {
        if let Some(field) = cursor.field_name() {
             eprintln!("{}  Field: {}", indent, field);
        }
        dump_tree(child, source, depth + 1);
    }
}
