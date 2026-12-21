  String removeInlineComment(String line) {
    // 支持行尾注释：value // comment 或 value;// comment。
    // 只处理配置值之后的注释，不影响 http:// 和 https://。
    var cleaned = line.replaceFirst(RegExp(r'(?:;\s*//|\s+//).*), '').trim();
    // 支持每条配置末尾使用分号作为结束符。
    if (cleaned.endsWith(';')) {
      cleaned = cleaned.substring(0, cleaned.length - 1).trimRight();
    }
    return cleaned;
  }