#pragma once

#include <qbytearray.h>
#include <qjsonarray.h>
#include <qjsondocument.h>
#include <qjsonobject.h>
#include <qlist.h>
#include <qstring.h>

#include <algorithm>
#include <cstdint>

// Pure request and reply handling for Arke's version 1 `search` command
// (docs/integration.md in the Arke repository). No process or file access.
namespace caelestia::shell::windows::arke {

struct Hit {
    QString path;
    bool isDir = false;
    // Bytes, or -1 when the index does not know the size.
    std::int64_t size = -1;
};

struct Reply {
    // "ok", "malformed", or the `error.code` Arke returned.
    QString status;
    QList<Hit> hits;
    // Matches in all, or -1 when Arke cannot tell.
    std::int64_t total = -1;
    bool more = false;
};

constexpr int MAX_LIMIT = 1000;

inline QByteArray searchRequest(const QString& query, int limit, const QString& kind) {
    QJsonObject request{
        { QStringLiteral("v"), 1 },
        { QStringLiteral("cmd"), QStringLiteral("search") },
        { QStringLiteral("query"), query },
        { QStringLiteral("limit"), std::clamp(limit, 1, MAX_LIMIT) },
    };
    if (kind == QStringLiteral("file") || kind == QStringLiteral("folder"))
        request.insert(QStringLiteral("kind"), kind);
    return QJsonDocument(request).toJson(QJsonDocument::Compact) + '\n';
}

inline Reply parseSearchReply(const QByteArray& output) {
    Reply reply;
    reply.status = QStringLiteral("malformed");

    const auto document = QJsonDocument::fromJson(output.trimmed());
    if (!document.isObject())
        return reply;
    const auto root = document.object();
    if (root.value(QStringLiteral("v")).toInt() != 1)
        return reply;

    const auto error = root.value(QStringLiteral("error"));
    if (error.isObject()) {
        const auto code = error.toObject().value(QStringLiteral("code")).toString();
        if (!code.isEmpty())
            reply.status = code;
        return reply;
    }

    const auto hits = root.value(QStringLiteral("hits"));
    if (!hits.isArray())
        return reply;

    const auto values = hits.toArray();
    reply.hits.reserve(values.size());
    for (const auto& value : values) {
        const auto object = value.toObject();
        Hit hit;
        hit.path = object.value(QStringLiteral("path")).toString();
        if (hit.path.isEmpty())
            continue;
        hit.isDir = object.value(QStringLiteral("is_dir")).toBool();
        const auto size = object.value(QStringLiteral("size"));
        if (size.isDouble())
            hit.size = size.toInteger(-1);
        reply.hits.append(hit);
    }
    const auto total = root.value(QStringLiteral("total"));
    if (total.isDouble())
        reply.total = total.toInteger(-1);
    reply.more = root.value(QStringLiteral("more")).toBool();
    reply.status = QStringLiteral("ok");
    return reply;
}

} // namespace caelestia::shell::windows::arke
