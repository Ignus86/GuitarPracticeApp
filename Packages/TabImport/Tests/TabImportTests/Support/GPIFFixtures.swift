import Foundation

/// Hand-written GPIF documents (Guitar Pro 7/8 score.gpif), covering the features Alpha 1 must read.
enum GPIFFixtures {
    /// Two tracks (drums + lead in drop D, capo 2), three bars:
    /// bar 1: repeat start, 4/4, quarters: palm-muted low D, bent+vibrato hammer origin, legato-slide hammer destination, chord (harmonic + dead ghost)
    /// bar 2: repeat end x2, first ending, eighth-triplet rests + dotted half rest
    /// bar 3: 6/8, second ending, marker "Outro", tempo change at half bar, tied note, grace note, rest
    static let fullSong = """
    <?xml version="1.0" encoding="utf-8"?>
    <GPIF>
      <GPRevision>12021</GPRevision>
      <Score>
        <Title><![CDATA[Test Solo]]></Title>
        <Artist><![CDATA[Tester]]></Artist>
        <Album><![CDATA[Fixtures]]></Album>
      </Score>
      <MasterTrack>
        <Tracks>0 1</Tracks>
        <Automations>
          <Automation><Type>Tempo</Type><Linear>false</Linear><Bar>0</Bar><Position>0</Position><Visible>true</Visible><Value>120 2</Value></Automation>
          <Automation><Type>Tempo</Type><Linear>false</Linear><Bar>2</Bar><Position>0.5</Position><Visible>true</Visible><Value>180 1</Value></Automation>
        </Automations>
      </MasterTrack>
      <Tracks>
        <Track id="0">
          <Name><![CDATA[Drums]]></Name>
          <InstrumentSet><Name>Drums</Name><Type>drumKit</Type></InstrumentSet>
          <Staves><Staff><Properties></Properties></Staff></Staves>
        </Track>
        <Track id="1">
          <Name><![CDATA[Lead]]></Name>
          <InstrumentSet><Name>Electric Guitar</Name><Type>electricGuitar</Type></InstrumentSet>
          <Staves>
            <Staff>
              <Properties>
                <Property name="CapoFret"><Fret>2</Fret></Property>
                <Property name="Tuning"><Pitches>38 45 50 55 59 64</Pitches></Property>
              </Properties>
            </Staff>
          </Staves>
        </Track>
      </Tracks>
      <MasterBars>
        <MasterBar><Time>4/4</Time><Repeat start="true" end="false" count="0"/><Bars>0 3</Bars></MasterBar>
        <MasterBar><Time>4/4</Time><Repeat start="false" end="true" count="2"/><AlternateEndings>1</AlternateEndings><Bars>1 4</Bars></MasterBar>
        <MasterBar><Time>6/8</Time><AlternateEndings>2</AlternateEndings><Section><Letter>A</Letter><Text>Outro</Text></Section><Bars>2 5</Bars></MasterBar>
      </MasterBars>
      <Bars>
        <Bar id="0"><Voices>0 -1 -1 -1</Voices></Bar>
        <Bar id="1"><Voices>0 -1 -1 -1</Voices></Bar>
        <Bar id="2"><Voices>4 -1 -1 -1</Voices></Bar>
        <Bar id="3"><Voices>1 -1 -1 -1</Voices></Bar>
        <Bar id="4"><Voices>2 -1 -1 -1</Voices></Bar>
        <Bar id="5"><Voices>3 -1 -1 -1</Voices></Bar>
      </Bars>
      <Voices>
        <Voice id="0"><Beats>0</Beats></Voice>
        <Voice id="1"><Beats>1 2 3 4</Beats></Voice>
        <Voice id="2"><Beats>9 10 11 12</Beats></Voice>
        <Voice id="3"><Beats>6 7 8</Beats></Voice>
        <Voice id="4"><Beats>13 14</Beats></Voice>
      </Voices>
      <Beats>
        <Beat id="0"><Rhythm ref="1"/></Beat>
        <Beat id="1"><Rhythm ref="0"/><Notes>0</Notes></Beat>
        <Beat id="2"><Rhythm ref="0"/><Notes>1</Notes></Beat>
        <Beat id="3"><Rhythm ref="0"/><Notes>2</Notes></Beat>
        <Beat id="4"><Rhythm ref="0"/><Notes>3 4</Notes></Beat>
        <Beat id="6"><Rhythm ref="3"/><Notes>5</Notes></Beat>
        <Beat id="7"><GraceNotes>BeforeBeat</GraceNotes><Rhythm ref="5"/><Notes>6</Notes></Beat>
        <Beat id="8"><Rhythm ref="3"/></Beat>
        <Beat id="9"><Rhythm ref="2"/></Beat>
        <Beat id="10"><Rhythm ref="2"/></Beat>
        <Beat id="11"><Rhythm ref="2"/></Beat>
        <Beat id="12"><Rhythm ref="4"/></Beat>
        <Beat id="13"><Rhythm ref="3"/></Beat>
        <Beat id="14"><Rhythm ref="3"/></Beat>
      </Beats>
      <Notes>
        <Note id="0">
          <Properties>
            <Property name="String"><String>0</String></Property>
            <Property name="Fret"><Fret>0</Fret></Property>
            <Property name="PalmMuted"><Enable/></Property>
          </Properties>
        </Note>
        <Note id="1">
          <Vibrato>Wide</Vibrato>
          <Properties>
            <Property name="String"><String>5</String></Property>
            <Property name="Fret"><Fret>12</Fret></Property>
            <Property name="Bended"><Enable/></Property>
            <Property name="BendOriginValue"><Float>0</Float></Property>
            <Property name="BendDestinationOffset"><Float>60</Float></Property>
            <Property name="BendDestinationValue"><Float>100</Float></Property>
            <Property name="HopoOrigin"><Enable/></Property>
          </Properties>
        </Note>
        <Note id="2">
          <Properties>
            <Property name="String"><String>5</String></Property>
            <Property name="Fret"><Fret>10</Fret></Property>
            <Property name="HopoDestination"><Enable/></Property>
            <Property name="Slide"><Flags>2</Flags></Property>
          </Properties>
        </Note>
        <Note id="3">
          <Properties>
            <Property name="String"><String>4</String></Property>
            <Property name="Fret"><Fret>12</Fret></Property>
            <Property name="HarmonicType"><HType>Natural</HType></Property>
            <Property name="HarmonicFret"><HFret>12</HFret></Property>
          </Properties>
        </Note>
        <Note id="4">
          <AntiAccent>Normal</AntiAccent>
          <LetRing/>
          <Properties>
            <Property name="String"><String>3</String></Property>
            <Property name="Fret"><Fret>9</Fret></Property>
            <Property name="Muted"><Enable/></Property>
          </Properties>
        </Note>
        <Note id="5">
          <Tie origin="false" destination="true"/>
          <Properties>
            <Property name="String"><String>5</String></Property>
            <Property name="Fret"><Fret>15</Fret></Property>
            <Property name="Slide"><Flags>17</Flags></Property>
          </Properties>
        </Note>
        <Note id="6">
          <Properties>
            <Property name="String"><String>5</String></Property>
            <Property name="Fret"><Fret>14</Fret></Property>
          </Properties>
        </Note>
      </Notes>
      <Rhythms>
        <Rhythm id="0"><NoteValue>Quarter</NoteValue></Rhythm>
        <Rhythm id="1"><NoteValue>Whole</NoteValue></Rhythm>
        <Rhythm id="2"><NoteValue>Eighth</NoteValue><PrimaryTuplet num="3" den="2"/></Rhythm>
        <Rhythm id="3"><NoteValue>Quarter</NoteValue><AugmentationDot count="1"/></Rhythm>
        <Rhythm id="4"><NoteValue>Half</NoteValue><AugmentationDot count="1"/></Rhythm>
        <Rhythm id="5"><NoteValue>16th</NoteValue></Rhythm>
      </Rhythms>
    </GPIF>
    """

    static func gpFile(_ gpif: String) -> Data {
        var writer = TestZipWriter()
        writer.add("VERSION", "7.0")
        writer.add("Content/score.gpif", gpif)
        return writer.data()
    }
}
