/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if os(iOS)
import CoreGraphics
@_spi(Internal)
import DatadogInternal
import Testing
@_spi(Internal)
import TestUtilities
import UIKit
@_spi(Internal)
@testable import DatadogSessionReplay

@Suite(.datadogTesting)
struct LayerSnapshotProcessorTests {
    @Test("First layer tree snapshot starts a segment and processes resources")
    func firstLayerTreeSnapshotStartsSegmentAndProcessesResources() throws {
        // Given
        let fixture = Fixture()
        let leaf = CALayerSnapshot.mockWith(
            replayID: 2,
            absoluteFrame: CGRect(x: 10, y: 20, width: 30, height: 40)
        )
        let snapshot = LayerTreeSnapshot.mockWith(root: .mockRoot(sublayers: [leaf]))
        let imageSnapshot = ContentSnapshot.mockAny(
            image: .mockWith(color: .red),
            frame: leaf.absoluteFrame,
            hasLayerSemantics: false,
            imagePrivacyLevel: .maskNone
        )

        // When
        fixture.processor.process(
            layerTreeSnapshot: snapshot,
            imageSnapshots: .init(contentSnapshots: [2: .success(imageSnapshot)]),
            touchSnapshot: nil
        )

        // Then
        let enrichedRecord = try #require(fixture.recordWriter.records.first)
        #expect(fixture.recordWriter.records.count == 1)
        #expect(enrichedRecord.records.map(\.type) == [.meta, .focus, .fullSnapshot])
        #expect(enrichedRecord.records[2].fullSnapshot?.data.wireframes.count == 1)

        #expect(fixture.resourceProcessor.processedResources.count == 1)
        #expect(fixture.resourceProcessor.resources.count == 1)
        #expect(fixture.resourceProcessor.processedResources.first?.context.application.id == "app-id")
        #expect(fixture.core.recordsCountByViewID == ["view-id": 3])
    }

    @Test("Publishes heatmap identifiers with descendant lookup")
    @MainActor
    func publishesHeatmapIdentifiersWithDescendantLookup() throws {
        // Given
        let fixture = Fixture()
        let rootView = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        rootView.accessibilityIdentifier = "root"

        let button = UIView(frame: CGRect(x: 10, y: 20, width: 30, height: 40))
        button.accessibilityIdentifier = "button"
        button.backgroundColor = .red
        rootView.addSubview(button)

        let root = try #require(
            CALayerSnapshot(from: rootView.layer, in: .mockAny(heatmapsEnabled: true))
        )
        let snapshot = LayerTreeSnapshot.mockWith(root: root)

        // When
        fixture.processor.process(
            layerTreeSnapshot: snapshot,
            imageSnapshots: .init(),
            touchSnapshot: nil
        )

        // Then
        #expect(fixture.heatmapIdentifierRegistry.requiresDescendantLookup)
        #expect(fixture.heatmapIdentifierRegistry.identifiers.count == 1)
        #expect(
            fixture.heatmapIdentifierRegistry.heatmapIdentifier(
                for: ObjectIdentifier(button.layer)
            ) != nil
        )
    }

    @Test("Same context writes wireframe, composition tree, viewport, and touch records in order")
    func sameContextWritesMutationViewportAndTouchRecordsInOrder() throws {
        // Given
        let fixture = Fixture()
        let firstSnapshot = LayerTreeSnapshot.mockWith(
            date: Date(timeIntervalSince1970: 1),
            viewportSize: CGSize(width: 100, height: 200),
            root: .mockRoot(sublayers: [
                .mockWith(
                    replayID: 2,
                    absoluteFrame: CGRect(x: 0, y: 0, width: 10, height: 10),
                    backgroundColor: UIColor.red.cgColor
                )
            ])
        )
        let secondSnapshot = LayerTreeSnapshot.mockWith(
            date: Date(timeIntervalSince1970: 2),
            viewportSize: CGSize(width: 200, height: 100),
            root: .mockRoot(
                absoluteFrame: CGRect(x: 0, y: 0, width: 200, height: 100),
                sublayers: [
                    .mockWith(
                        replayID: 2,
                        absoluteFrame: CGRect(x: 0, y: 0, width: 20, height: 10),
                        backgroundColor: UIColor.red.cgColor
                    ),
                    .mockWith(
                        replayID: 3,
                        absoluteFrame: CGRect(x: 20, y: 0, width: 10, height: 10),
                        backgroundColor: UIColor.blue.cgColor
                    )
                ]
            )
        )
        let touchSnapshot = TouchSnapshot(
            date: Date(timeIntervalSince1970: 2),
            touches: [
                .init(id: 42, phase: .down, date: Date(), position: CGPoint(x: 12, y: 34), touchOverride: nil)
            ]
        )

        // When
        fixture.processor.process(
            layerTreeSnapshot: firstSnapshot,
            imageSnapshots: .init(),
            touchSnapshot: nil
        )
        fixture.processor.process(
            layerTreeSnapshot: secondSnapshot,
            imageSnapshots: .init(),
            touchSnapshot: touchSnapshot
        )

        // Then
        let enrichedRecord = try #require(fixture.recordWriter.records.last)
        #expect(enrichedRecord.records.map(\.type) == [
            .incrementalSnapshot,
            .incrementalSnapshot,
            .incrementalSnapshot,
            .incrementalSnapshot
        ])

        #expect(enrichedRecord.records.map(\.timestamp) == [2_000, 2_000, 2_000, 2_000])
        #expect(enrichedRecord.records[0].incrementalSnapshot?.mutationData != nil)
        #expect(enrichedRecord.records[1].incrementalSnapshot?.compositionTreeMutationData != nil)
        #expect(enrichedRecord.records[2].incrementalSnapshot?.viewportResizeData != nil)
        #expect(enrichedRecord.records[3].incrementalSnapshot?.pointerInteractionData != nil)
        #expect(fixture.core.recordsCountByViewID == ["view-id": 7])
    }

    @Test("Changes emit adjacent mutation pairs in one batch", arguments: [false, true], [false, true])
    func changesEmitMutationPairs(wireframesChange: Bool, compositionTreeChanges: Bool) throws {
        // Given
        let fixture = Fixture()
        let firstSnapshot = mutationSnapshot(date: 1)
        let secondSnapshot = mutationSnapshot(
            date: 2,
            wireframesChange: wireframesChange,
            compositionTreeChanges: compositionTreeChanges
        )
        fixture.processor.process(layerTreeSnapshot: firstSnapshot, imageSnapshots: .init(), touchSnapshot: nil)

        // When
        fixture.processor.process(layerTreeSnapshot: secondSnapshot, imageSnapshots: .init(), touchSnapshot: nil)

        // Then
        guard wireframesChange || compositionTreeChanges else {
            #expect(fixture.recordWriter.records.count == 1)
            #expect(fixture.core.recordsCountByViewID == ["view-id": 3])
            return
        }

        try #require(fixture.recordWriter.records.count == 2)
        let batch = fixture.recordWriter.records[1]
        try #require(batch.records.count == 2)
        #expect(batch.records.map(\.timestamp) == [2_000, 2_000])
        let wireframeMutation = try #require(batch.records[0].incrementalSnapshot?.mutationData)
        let compositionTreeMutation = try #require(batch.records[1].incrementalSnapshot?.compositionTreeMutationData)
        #expect(wireframeMutation.updates.count == (wireframesChange ? 1 : 0))
        #expect((compositionTreeMutation.root != nil) == compositionTreeChanges)
        #expect(fixture.core.recordsCountByViewID == ["view-id": 5])
    }

    @Test("Unchanged content still emits viewport and touch records")
    func unchangedContentEmitsViewportAndTouchRecords() throws {
        // Given
        let fixture = Fixture()
        let firstSnapshot = LayerTreeSnapshot.mockWith(
            date: Date(timeIntervalSince1970: 1),
            viewportSize: CGSize(width: 100, height: 200)
        )
        let secondSnapshot = LayerTreeSnapshot.mockWith(
            date: Date(timeIntervalSince1970: 2),
            viewportSize: CGSize(width: 200, height: 100),
            root: firstSnapshot.root
        )
        let touchSnapshot = TouchSnapshot(
            date: secondSnapshot.date,
            touches: [.init(id: 42, phase: .down, date: secondSnapshot.date, position: .zero, touchOverride: nil)]
        )
        fixture.processor.process(layerTreeSnapshot: firstSnapshot, imageSnapshots: .init(), touchSnapshot: nil)

        // When
        fixture.processor.process(
            layerTreeSnapshot: secondSnapshot,
            imageSnapshots: .init(),
            touchSnapshot: touchSnapshot
        )

        // Then
        try #require(fixture.recordWriter.records.count == 2)
        let records = fixture.recordWriter.records[1].records
        try #require(records.count == 2)
        #expect(records[0].incrementalSnapshot?.viewportResizeData != nil)
        #expect(records[1].incrementalSnapshot?.pointerInteractionData != nil)
        #expect(fixture.core.recordsCountByViewID == ["view-id": 5])
    }

    @Test("An embedded-content slot change falls back to a full snapshot and updates state")
    func embeddedContentSlotChangeFallsBackToFullSnapshotAndUpdatesState() throws {
        // Given
        let fixture = Fixture()
        let firstSnapshot = LayerTreeSnapshot.mockWith(
            date: Date(timeIntervalSince1970: 1),
            embeddedContentSlots: [2: "slot-a"]
        )
        let secondSnapshot = LayerTreeSnapshot.mockWith(
            date: Date(timeIntervalSince1970: 2),
            root: .mockRoot(absoluteFrame: CGRect(x: 0, y: 0, width: 200, height: 200)),
            embeddedContentSlots: [2: "slot-b"]
        )
        fixture.processor.process(layerTreeSnapshot: firstSnapshot, imageSnapshots: .init(), touchSnapshot: nil)

        // When
        fixture.processor.process(layerTreeSnapshot: secondSnapshot, imageSnapshots: .init(), touchSnapshot: nil)
        fixture.processor.process(layerTreeSnapshot: secondSnapshot, imageSnapshots: .init(), touchSnapshot: nil)

        // Then
        try #require(fixture.recordWriter.records.count == 2)
        let records = fixture.recordWriter.records[1].records
        #expect(records.map(\.type) == [.fullSnapshot])
        let fullSnapshot = try #require(records.first?.fullSnapshot)
        #expect(fullSnapshot.timestamp == 2_000)
        #expect(fullSnapshot.data.compositionTree?.root.width == 200)
        #expect(fullSnapshot.data.wireframes.count == 1)
        guard case .embeddedContentWireframe(let wireframe) = try #require(fullSnapshot.data.wireframes.first) else {
            Issue.record("Expected an embedded-content wireframe.")
            return
        }
        #expect(wireframe.slotId == "slot-b")
        #expect(fixture.telemetry.messages.firstError() != nil)
        #expect(fixture.core.recordsCountByViewID == ["view-id": 4])
    }

    @Test("RUM context change starts a new segment")
    func rumContextChangeStartsNewSegment() throws {
        // Given
        let fixture = Fixture()
        let firstSnapshot = LayerTreeSnapshot.mockWith(viewID: "view-1")
        let secondSnapshot = LayerTreeSnapshot.mockWith(viewID: "view-2")

        // When
        fixture.processor.process(
            layerTreeSnapshot: firstSnapshot,
            imageSnapshots: .init(),
            touchSnapshot: nil
        )
        fixture.processor.process(
            layerTreeSnapshot: secondSnapshot,
            imageSnapshots: .init(),
            touchSnapshot: nil
        )

        // Then
        let enrichedRecord = try #require(fixture.recordWriter.records.last)
        #expect(fixture.recordWriter.records.count == 2)
        #expect(enrichedRecord.viewID == "view-2")
        #expect(enrichedRecord.records.map(\.type) == [.meta, .focus, .fullSnapshot])
        #expect(fixture.core.recordsCountByViewID == ["view-1": 3, "view-2": 3])
    }

    @Test("Wireframe type changes use incremental mutations and update state")
    func wireframeTypeChangesUseIncrementalMutationsAndUpdateState() throws {
        // Given
        let fixture = Fixture()
        let shapeSnapshot = LayerTreeSnapshot.mockWith(root: .mockRoot(sublayers: [
            .mockWith(
                replayID: 2,
                absoluteFrame: CGRect(x: 0, y: 0, width: 10, height: 10),
                backgroundColor: UIColor.red.cgColor
            )
        ]))
        let privateSnapshot = LayerTreeSnapshot.mockWith(root: .mockRoot(sublayers: [
            .mockWith(
                replayID: 2,
                absoluteFrame: CGRect(x: 0, y: 0, width: 10, height: 10),
                isPrivate: true
            )
        ]))

        // When
        fixture.processor.process(
            layerTreeSnapshot: shapeSnapshot,
            imageSnapshots: .init(),
            touchSnapshot: nil
        )
        fixture.processor.process(
            layerTreeSnapshot: privateSnapshot,
            imageSnapshots: .init(),
            touchSnapshot: nil
        )
        fixture.processor.process(
            layerTreeSnapshot: privateSnapshot,
            imageSnapshots: .init(),
            touchSnapshot: nil
        )

        // Then
        let shapeWireframeID = Int64(namespace: .shape, replayID: 2)
        let placeholderWireframeID = Int64(namespace: .placeholder, replayID: 2)
        let mutationRecord = try #require(
            fixture.recordWriter.records[1].records[0].incrementalSnapshot?.mutationData
        )
        let compositionTreeMutationRecord = try #require(
            fixture.recordWriter.records[1].records[1]
                .incrementalSnapshot?.compositionTreeMutationData
        )

        #expect(fixture.recordWriter.records.count == 2)
        #expect(fixture.recordWriter.records[1].records.map(\.type) == [
            .incrementalSnapshot,
            .incrementalSnapshot
        ])
        #expect(mutationRecord.adds.map(\.wireframe.id) == [placeholderWireframeID])
        #expect(mutationRecord.removes.map(\.id) == [shapeWireframeID])
        #expect(mutationRecord.updates.isEmpty)
        #expect(compositionTreeMutationRecord.root?.children == [
            .init(id: placeholderWireframeID, type: .wireframe)
        ])
        #expect(fixture.telemetry.messages.firstError() == nil)
        #expect(fixture.core.recordsCountByViewID == ["view-id": 5])
    }
}

private extension LayerSnapshotProcessorTests {
    func mutationSnapshot(
        date: TimeInterval,
        wireframesChange: Bool = false,
        compositionTreeChanges: Bool = false
    ) -> LayerTreeSnapshot {
        LayerTreeSnapshot.mockWith(
            date: Date(timeIntervalSince1970: date),
            root: .mockRoot(
                absoluteFrame: CGRect(x: 0, y: 0, width: compositionTreeChanges ? 200 : 100, height: 200),
                sublayers: [
                    .mockWith(
                        replayID: 2,
                        absoluteFrame: CGRect(x: 0, y: 0, width: 10, height: 10),
                        backgroundColor: wireframesChange ? UIColor.blue.cgColor : UIColor.red.cgColor
                    )
                ]
            )
        )
    }

    final class Fixture {
        let core = PassthroughCoreMock()
        let recordWriter = RecordWriterMock()
        let resourceProcessor = ResourceProcessorSpy()
        let heatmapIdentifierRegistry = HeatmapIdentifierRegistryMock()
        let telemetry = TelemetryMock()
        let processor: LayerSnapshotProcessor

        init() {
            processor = LayerSnapshotProcessor(
                queue: NoQueue(),
                recordWriter: recordWriter,
                resourceProcessor: resourceProcessor,
                replayContextPublisher: SRContextPublisher(core: core),
                heatmapIdentifierRegistry: heatmapIdentifierRegistry,
                redactor: .init(),
                telemetry: telemetry
            )
        }
    }
}

private final class RecordWriterMock: RecordWriting {
    var records: [EnrichedRecord] = []

    func write(nextRecord: EnrichedRecord) {
        records.append(nextRecord)
    }
}

private extension PassthroughCoreMock {
    var recordsCountByViewID: [String: Int64]? {
        context.additionalContext(
            ofType: SessionReplayCoreContext.RecordsCount.self
        )?.value
    }
}

private extension SRRecord {
    enum RecordType: Equatable {
        case meta
        case focus
        case fullSnapshot
        case incrementalSnapshot
        case other
    }

    var type: RecordType {
        switch self {
        case .metaRecord:
            return .meta
        case .focusRecord:
            return .focus
        case .fullSnapshotRecord:
            return .fullSnapshot
        case .incrementalSnapshotRecord:
            return .incrementalSnapshot
        case .viewEndRecord, .visualViewportRecord:
            return .other
        }
    }

    var fullSnapshot: SRFullSnapshotRecord? {
        guard case let .fullSnapshotRecord(record) = self else {
            return nil
        }
        return record
    }

    var incrementalSnapshot: SRIncrementalSnapshotRecord? {
        guard case let .incrementalSnapshotRecord(record) = self else {
            return nil
        }
        return record
    }
}

private extension SRIncrementalSnapshotRecord {
    var mutationData: SRIncrementalSnapshotRecord.Data.MutationData? {
        guard case let .mutationData(data) = self.data else {
            return nil
        }
        return data
    }

    var compositionTreeMutationData: SRCompositionTreeMutationData? {
        guard case let .compositionTreeMutationData(data) = self.data else {
            return nil
        }
        return data
    }

    var viewportResizeData: SRIncrementalSnapshotRecord.Data.ViewportResizeData? {
        guard case let .viewportResizeData(data) = self.data else {
            return nil
        }
        return data
    }

    var pointerInteractionData: SRIncrementalSnapshotRecord.Data.PointerInteractionData? {
        guard case let .pointerInteractionData(data) = self.data else {
            return nil
        }
        return data
    }
}
#endif
