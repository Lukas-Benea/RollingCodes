import Foundation

public enum ProjectTemplate: String, CaseIterable, Sendable {
    case java, maven, gradle, swiftPackage, swift, html, node, angular, next, python, sql, rust, empty

    public enum Category: String, CaseIterable, Sendable {
        case java = "Java", swift = "Swift", web = "Web", python = "Python", sql = "SQL", rust = "Rust", other = "Other"
    }

    public var category: Category {
        switch self {
        case .java, .maven, .gradle: .java
        case .swiftPackage, .swift: .swift
        case .html, .node, .angular, .next: .web
        case .python: .python
        case .sql: .sql
        case .rust: .rust
        case .empty: .other
        }
    }

    public var language: String {
        switch self {
        case .html, .node: "JavaScript"
        case .angular, .next: "TypeScript"
        case .empty: "None"
        default: category.rawValue
        }
    }

    public var title: String {
        switch self {
        case .java: "Simple Java"
        case .maven: "Maven"
        case .gradle: "Gradle"
        case .swiftPackage: "Swift Package"
        case .swift: "Simple Swift"
        case .html: "HTML / CSS / JavaScript"
        case .node: "Node.js"
        case .angular: "Angular"
        case .next: "Next.js"
        case .python: "Simple Python"
        case .sql: "SQL Exercise"
        case .rust: "Rust with Cargo"
        case .empty: "Empty Project"
        }
    }

    public var generatorName: String? {
        switch self {
        case .angular: "ng"
        case .next: "create-next-app"
        default: nil
        }
    }

    public func classify(_ project: inout LibraryProject) {
        switch self {
        case .java, .swift: project.type = "Source exercise"
        case .maven: project.type = "Maven"
        case .gradle: project.type = "Gradle"
        case .swiftPackage: project.type = "Swift Package"
        case .html, .angular, .next: project.type = "Web"
        case .node: project.type = "Node.js"
        case .python: project.type = "Python"
        case .sql: project.type = "SQL"
        case .rust: project.type = "Cargo"
        case .empty: project.type = "Unknown"
        }
        project.language = self == .empty ? "Unknown" : language
        project.framework = switch self {
        case .angular, .next: title
        default: ""
        }
        project.confidence = self == .empty ? 0 : 1
    }

    func files(slug: String) -> [String: String] {
        let javaMain = """
            public final class Main {
                public static void main(String[] args) {
                    System.out.println("Hello, world!");
                }
            }
            """
        let swiftMain = "print(\"Hello, world!\")"
        switch self {
        case .java:
            return ["src/Main.java": javaMain, ".gitignore": "out/\n*.class",
                    "README.md": "# Java\n\n`javac -d out src/Main.java`\n\n`java -cp out Main`"]
        case .maven:
            return ["src/main/java/Main.java": javaMain, ".gitignore": "target/",
                    "pom.xml": """
                    <project xmlns="http://maven.apache.org/POM/4.0.0"
                             xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
                             xsi:schemaLocation="http://maven.apache.org/POM/4.0.0 https://maven.apache.org/xsd/maven-4.0.0.xsd">
                      <modelVersion>4.0.0</modelVersion>
                      <groupId>example</groupId>
                      <artifactId>\(slug)</artifactId>
                      <version>1.0.0-SNAPSHOT</version>
                      <properties>
                        <maven.compiler.source>17</maven.compiler.source>
                        <maven.compiler.target>17</maven.compiler.target>
                        <project.build.sourceEncoding>UTF-8</project.build.sourceEncoding>
                      </properties>
                    </project>
                    """]
        case .gradle:
            return ["src/main/java/Main.java": javaMain, ".gitignore": ".gradle/\nbuild/",
                    "settings.gradle": "rootProject.name = '\(slug)'",
                    "build.gradle": """
                    plugins {
                        id 'application'
                    }
                    java {
                        toolchain {
                            languageVersion = JavaLanguageVersion.of(17)
                        }
                    }
                    application {
                        mainClass = 'Main'
                    }
                    """]
        case .swiftPackage:
            return ["Sources/App/main.swift": swiftMain, ".gitignore": ".build/\n.swiftpm/",
                    "Package.swift": """
                    // swift-tools-version: 5.9
                    import PackageDescription

                    let package = Package(
                        name: "\(slug)",
                        targets: [.executableTarget(name: "App")]
                    )
                    """]
        case .swift:
            return ["main.swift": swiftMain, "README.md": "# Swift\n\n`swift main.swift`"]
        case .html:
            return ["index.html": """
                    <!doctype html>
                    <html lang="en">
                      <head>
                        <meta charset="utf-8">
                        <meta name="viewport" content="width=device-width, initial-scale=1">
                        <title>Web project</title>
                        <link rel="stylesheet" href="styles.css">
                        <script src="script.js" defer></script>
                      </head>
                      <body>
                        <main>
                          <h1>Hello, world!</h1>
                          <button type="button">Say hello</button>
                          <p role="status"></p>
                        </main>
                      </body>
                    </html>
                    """,
                    "styles.css": """
                    :root { color-scheme: light dark; }
                    body { font: 1rem system-ui, sans-serif; margin: 3rem; }
                    """,
                    "script.js": """
                    document.querySelector('button').addEventListener('click', () => {
                      document.querySelector('[role="status"]').textContent = 'Hello!';
                    });
                    """]
        case .node:
            return ["src/index.js": "console.log('Hello, world!');", ".gitignore": "node_modules/",
                    "package.json": """
                    {
                      "name": "\(slug)",
                      "version": "1.0.0",
                      "private": true,
                      "type": "module",
                      "scripts": { "start": "node src/index.js" }
                    }
                    """]
        case .python:
            return [".gitignore": "__pycache__/\n.venv/",
                    "main.py": """
                    def main():
                        print("Hello, world!")


                    if __name__ == "__main__":
                        main()
                    """,
                    "README.md": "# Python\n\n`python3 main.py`"]
        case .sql:
            return ["queries.sql": "SELECT id, name FROM students ORDER BY name;",
                    "schema.sql": """
                    CREATE TABLE students (
                        id INTEGER PRIMARY KEY,
                        name TEXT NOT NULL
                    );

                    INSERT INTO students (id, name) VALUES (1, 'Ada'), (2, 'Grace');
                    """, "README.md": "# SQL exercise\n\nRun `schema.sql`, then `queries.sql` in SQLite."]
        case .rust:
            return ["src/main.rs": "fn main() {\n    println!(\"Hello, world!\");\n}",
                    ".gitignore": "/target/",
                    "Cargo.toml": """
                    [package]
                    name = "\(slug)"
                    version = "0.1.0"
                    edition = "2021"
                    """]
        case .empty, .angular, .next:
            return [:]
        }
    }
}
