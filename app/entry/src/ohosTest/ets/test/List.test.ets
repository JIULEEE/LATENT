/**
 * 做什么：ohosTest 用例清单。
 * 依赖谁：params/format/path 三个测试文件。
 * 被谁用：DevEco Test Runner。
 */
import paramsTest from './params.test';
import formatTest from './format.test';
import pathTest from './path.test';

export default function tests() {
  paramsTest();
  formatTest();
  pathTest();
}
