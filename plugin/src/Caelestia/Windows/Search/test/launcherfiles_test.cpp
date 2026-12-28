#include <qdir.h>
#include <qfile.h>
#include <qsignalspy.h>
#include <qtemporarydir.h>
#include <qtest.h>

#include "arkereply.hpp"
#include "launcherfiles.hpp"

using namespace caelestia::shell::windows;
using namespace Qt::StringLiterals;

class LauncherFilesTest : public QObject {
    Q_OBJECT

private slots:
    void requestIsOneJsonLine() {
        const auto bytes = arke::searchRequest(QStringLiteral("a \"b\" \u00dc"), 5000, QStringLiteral("file"));
        QVERIFY(bytes.endsWith('\n'));
        QCOMPARE(bytes.count('\n'), 1);
        const auto request = QJsonDocument::fromJson(bytes).object();
        QCOMPARE(request.value(u"v"_s).toInt(), 1);
        QCOMPARE(request.value(u"cmd"_s).toString(), QStringLiteral("search"));
        QCOMPARE(request.value(u"query"_s).toString(), QStringLiteral("a \"b\" \u00dc"));
        QCOMPARE(request.value(u"limit"_s).toInt(), 1000);
        QCOMPARE(request.value(u"kind"_s).toString(), QStringLiteral("file"));
        QVERIFY(!QJsonDocument::fromJson(arke::searchRequest(u"x"_s, 0, u"other"_s)).object().contains(u"kind"_s));
        QCOMPARE(QJsonDocument::fromJson(arke::searchRequest(u"x"_s, 0, {})).object().value(u"limit"_s).toInt(), 1);
    }

    void replyKeepsHitsAndTotals() {
        const auto reply = arke::parseSearchReply(R"({"v":1,"hits":[
            {"path":"C:\\a\\r.pdf","is_dir":false,"size":5000000000},
            {"path":"C:\\a","is_dir":true,"size":null},
            {"is_dir":true}],"more":true,"total":128,"later":1})");
        QCOMPARE(reply.status, QStringLiteral("ok"));
        QCOMPARE(reply.hits.size(), 2);
        QCOMPARE(reply.hits.at(0).size, 5000000000);
        QCOMPARE(reply.hits.at(1).size, -1);
        QVERIFY(reply.hits.at(1).isDir);
        QCOMPARE(reply.total, 128);
        QVERIFY(reply.more);
        QCOMPARE(arke::parseSearchReply(R"({"v":1,"hits":[],"more":false,"total":null})").total, -1);
    }

    void replyReportsErrors() {
        QCOMPARE(arke::parseSearchReply(R"({"v":1,"error":{"code":"unavailable","message":"off"}})").status,
            QStringLiteral("unavailable"));
        for (const auto* text : { "", "not json", "[]", R"({"v":2,"hits":[]})", R"({"v":1})" })
            QCOMPARE(arke::parseSearchReply(text).status, QStringLiteral("malformed"));
    }

    void missingExecutableReportsOnlyTheNewestSearch() {
        LauncherFiles files;
        QSignalSpy spy(&files, &LauncherFiles::searchFinished);
        const auto missing = QDir::tempPath() + QStringLiteral("/no-such-dir/arke.exe");
        files.search(missing, QStringLiteral("a"), 5, {});
        files.search(missing, QStringLiteral("ab"), 5, {});
        const auto last = files.search(missing, QStringLiteral("abc"), 5, {});
        QTRY_COMPARE(spy.count(), 1);
        QCOMPARE(spy.at(0).at(0).toInt(), last);
        QCOMPARE(spy.at(0).at(1).toString(), QStringLiteral("start-failed"));
        files.search(missing, QStringLiteral("abcd"), 5, {});
        files.cancel();
        QTest::qWait(200);
        QCOMPARE(spy.count(), 1);
    }

    void inspectReadsDetailsAndText() {
        QTemporaryDir dir;
        const auto path = dir.filePath(QStringLiteral("note.md"));
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write("# One\r\ntwo");
        file.close();

        LauncherFiles files;
        QSignalSpy spy(&files, &LauncherFiles::inspected);
        files.inspect(path);
        QTRY_COMPARE(spy.count(), 1);
        const auto details = spy.at(0).at(1).toMap();
        if (!details.contains(u"exists"_s))
            QSKIP("The temporary directory is not on a fixed drive.");
        QCOMPARE(details.value(u"size"_s).toDouble(), 10.0);
        QCOMPARE(details.value(u"text"_s).toString(), QStringLiteral("# One\ntwo"));
        QVERIFY(details.value(u"local"_s).toBool());
        QVERIFY(details.value(u"modified"_s).toDouble() > 1.6e12);

        files.inspect(dir.path());
        QTRY_COMPARE(spy.count(), 2);
        QVERIFY(spy.at(1).at(1).toMap().value(u"isDir"_s).toBool());
        QVERIFY(!spy.at(1).at(1).toMap().contains(u"text"_s));

        files.inspect(dir.filePath(QStringLiteral("gone.txt")));
        QTRY_COMPARE(spy.count(), 3);
        QVERIFY(spy.at(2).at(1).toMap().isEmpty());
    }
};

QTEST_MAIN(LauncherFilesTest)
#include "launcherfiles_test.moc"
