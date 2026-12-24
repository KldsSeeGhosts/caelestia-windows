#include <QtTest/QtTest>

#include "lockinput.hpp"

using namespace caelestia::shell::windows;

class LockInputTest: public QObject {
	Q_OBJECT

private slots:
	void swallowsWindowsKeys() {
		QVERIFY(lockInputShouldSwallow(VK_LWIN, false, false, true));
		QVERIFY(lockInputShouldSwallow(VK_RWIN, false, false, true));
		QVERIFY(lockInputShouldSwallow(VK_LWIN, true, true, true));
	}

	void swallowsTaskAndWindowSwitching() {
		QVERIFY(lockInputShouldSwallow(VK_TAB, false, true, true));
		QVERIFY(lockInputShouldSwallow(VK_ESCAPE, false, true, true));
		QVERIFY(lockInputShouldSwallow(VK_F4, false, true, true));
		QVERIFY(lockInputShouldSwallow(VK_ESCAPE, true, false, true));
		QVERIFY(lockInputShouldSwallow(VK_ESCAPE, true, true, true));
	}

	void releasesPass() {
		QVERIFY(!lockInputShouldSwallow(VK_LWIN, false, false, false));
		QVERIFY(!lockInputShouldSwallow(VK_RWIN, false, false, false));
		QVERIFY(!lockInputShouldSwallow(VK_TAB, false, true, false));
		QVERIFY(!lockInputShouldSwallow(VK_ESCAPE, true, true, false));
		QVERIFY(!lockInputShouldSwallow(VK_F4, false, true, false));
	}

	void preservesOrdinaryTyping() {
		for (int vk = 'A'; vk <= 'Z'; ++vk) QVERIFY(!lockInputShouldSwallow(vk, false, false, true));
		for (int vk = '0'; vk <= '9'; ++vk) QVERIFY(!lockInputShouldSwallow(vk, false, false, true));
		QVERIFY(!lockInputShouldSwallow(VK_BACK, false, false, true));
		QVERIFY(!lockInputShouldSwallow(VK_RETURN, false, false, true));
		QVERIFY(!lockInputShouldSwallow(VK_DELETE, false, false, true));
		QVERIFY(!lockInputShouldSwallow(VK_TAB, false, false, true));
		QVERIFY(!lockInputShouldSwallow(VK_ESCAPE, false, false, true));
		QVERIFY(!lockInputShouldSwallow(VK_F4, false, false, true));
	}
};

QTEST_APPLESS_MAIN(LockInputTest)
#include "lockinput_test.moc"
