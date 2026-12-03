import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yukvinc_mobile/main.dart' as app;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  app.MemberAuth.debugSetCookie('isolated-test-session');
  runApp(const MaterialApp(home: Probe()));
}
class Probe extends StatefulWidget {
  const Probe({super.key});
  @override State<Probe> createState() => _ProbeState();
}
class _ProbeState extends State<Probe> {
  late final app.RoadsideSharing sharing;
  String status='READY';
  bool stopped=false;
  @override void initState() {
    super.initState();
    final client=MockClient((request) async {
      final payload=jsonDecode(request.body) as Map;
      if(payload['share']==false) stopped=true;
      final expiry=DateTime.now().millisecondsSinceEpoch~/1000+180;
      return http.Response(jsonEncode({'ok':true,'expires_at':expiry,'stopped':stopped}),200,headers:{'content-type':'application/json; charset=utf-8'});
    });
    sharing=app.RoadsideSharing(app.YukApi(client:client),
      readPoint: () async => (latitude:39.9,longitude:32.85));
  }
  @override Widget build(BuildContext context) => Scaffold(body:Center(child:Column(
    mainAxisAlignment: MainAxisAlignment.center, children:[
      Text(status),
      ElevatedButton(onPressed:() async {
        final ok=await sharing.start();
        if(mounted)setState(()=>status=ok?'SHARING STARTED':'ERROR ${sharing.error}');
      },child:const Text('START SHARE')),
      ElevatedButton(onPressed:() async {
        await sharing.stop();
        if(mounted)setState(()=>status=stopped?'SHARING STOPPED':'STOP ERROR');
      },child:const Text('STOP SHARE'))
    ])));
  @override void dispose() { sharing.dispose();super.dispose(); }
}
